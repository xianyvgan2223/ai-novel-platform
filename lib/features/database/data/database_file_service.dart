// lib/features/database/data/database_file_service.dart
//
// 整库上传 / 拉取的本地文件操作：
// - 上传前把 WAL checkpoint 进主库，再读 .db 字节；
// - 拉取后先校验版本，再关闭连接、替换文件、重新打开。

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/db/database_helper.dart';
import '../../game/novel_game/model/db/novel_db_helper.dart';

class DatabaseFileException implements Exception {
  final String message;

  const DatabaseFileException(this.message);

  @override
  String toString() => message;
}

class DatabaseFileService {
  static const String deepseek = 'deepseek';
  static const String novel = 'novel';

  /// 本地数据库占用大小（主库 + WAL；不含 -shm）。文件不存在返回 0。
  static Future<int> localSizeBytes(String db) async {
    final path = db == novel
        ? await NovelDbHelper.databasePath
        : await DatabaseHelper.databasePath;
    var total = 0;
    for (final suffix in const <String>['', '-wal']) {
      final file = File('$path$suffix');
      if (await file.exists()) {
        total += await file.length();
      }
    }
    return total;
  }

  /// 读取当前数据库字节（上传用）。
  static Future<Uint8List> readBytes(String db) async {
    final isNovel = db == novel;
    final path = isNovel
        ? await NovelDbHelper.databasePath
        : await DatabaseHelper.databasePath;
    // WAL 模式下直接复制 .db 可能漏掉最近写入；先 checkpoint 再读。
    try {
      final database = isNovel
          ? await NovelDbHelper().database
          : await DatabaseHelper.database;
      await database.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {
      // checkpoint 失败不阻塞：至少能把主库文件传上去
    }
    final file = File(path);
    if (!await file.exists()) {
      throw DatabaseFileException(
        isNovel ? 'novel.db 还不存在，先在游戏里产生一些数据' : 'deepseek.db 不存在',
      );
    }
    return file.readAsBytes();
  }

  /// 用上传的字节覆盖本地数据库。
  ///
  /// 返回 null 表示成功；否则是可直接展示的错误文案。
  static Future<String?> importBytes(String db, Uint8List bytes) async {
    if (bytes.isEmpty) return '数据库文件为空';
    File? temp;
    try {
      final dir = await getTemporaryDirectory();
      temp = File(
        p.join(dir.path, 'db_pull_${DateTime.now().millisecondsSinceEpoch}.db'),
      );
      await temp.writeAsBytes(bytes, flush: true);
      return db == novel ? _importNovel(temp) : _importDeepseek(temp);
    } catch (e) {
      return '导入失败：$e';
    } finally {
      try {
        if (temp != null && await temp.exists()) await temp.delete();
      } catch (_) {
        // 临时文件删不掉不影响导入结果
      }
    }
  }

  static Future<String?> _importDeepseek(File source) async {
    final versionError = await DatabaseHelper.validateDbFile(source.path);
    if (versionError != null) return versionError;

    final bookkeeping = await DatabaseHelper.exportSyncBookkeeping();
    await DatabaseHelper.closeDatabase();
    final dstPath = await DatabaseHelper.databasePath;
    await _replaceFile(source.path, dstPath);
    await DatabaseHelper.database;
    await DatabaseHelper.importSyncBookkeeping(bookkeeping);
    return null;
  }

  static Future<String?> _importNovel(File source) async {
    final versionError = await _validateNovelDb(source.path);
    if (versionError != null) return versionError;

    await NovelDbHelper.closeDatabase();
    final dstPath = await NovelDbHelper.databasePath;
    await _replaceFile(source.path, dstPath);
    await NovelDbHelper().database;
    return null;
  }

  /// 替换主库文件，同时清掉可能残留的 -wal / -shm。
  static Future<void> _replaceFile(String sourcePath, String dstPath) async {
    for (final suffix in const <String>['', '-wal', '-shm']) {
      final file = File('$dstPath$suffix');
      if (await file.exists()) {
        await file.delete();
      }
    }
    await File(sourcePath).copy(dstPath);
  }

  static Future<String?> _validateNovelDb(String path) async {
    Database? test;
    try {
      test = await openDatabase(path, readOnly: true, singleInstance: false);
      final rows = await test.rawQuery('PRAGMA user_version');
      final version = (rows.first['user_version'] as int?) ?? 0;
      if (version > NovelDbHelper.databaseVersion) {
        return '数据库版本 v$version 高于当前应用 v${NovelDbHelper.databaseVersion}，请先升级 App';
      }
      return null;
    } catch (e) {
      return '无法读取数据库文件：$e';
    } finally {
      await test?.close();
    }
  }
}
