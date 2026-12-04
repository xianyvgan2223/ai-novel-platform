// lib/features/reader/data/reader_store.dart
//
// 阅读器书架存储：元信息放 index.json，正文一本一个 txt 文件。
//
// 为什么不用 SQLite：一本书动辄几万字，放进主库会撑大同步 / 备份体积；
// 阅读器数据只属于本机，用文件存储最简单，也不会参与整库同步。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import '../domain/reader_book.dart';
import '../reader_txt.dart';

/// 阅读器存储异常，message 可直接展示给用户。
class ReaderStoreException implements Exception {
  final String message;

  const ReaderStoreException(this.message);

  @override
  String toString() => message;
}

class ReaderStore {
  static const String _folderName = 'reader';
  static const String _booksDirName = 'books';
  static const String _indexName = 'index.json';

  /// 存储根目录；单测里可注入临时目录，正常运行时走应用文档目录。
  final Future<Directory> Function()? _rootProvider;

  ReaderStore({Future<Directory> Function()? rootDirectory})
    : _rootProvider = rootDirectory;

  /// 写操作串行化：连续下载多篇时不会互相覆盖 index.json。
  static Future<void> _writeLock = Future<void>.value();

  Future<T> _locked<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _writeLock = _writeLock.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<Directory> _rootDir() async {
    final override = _rootProvider;
    final Directory dir;
    if (override != null) {
      dir = await override();
    } else {
      final docs = await getApplicationDocumentsDirectory();
      dir = Directory('${docs.path}/$_folderName');
    }
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> _booksDir() async {
    final root = await _rootDir();
    final dir = Directory('${root.path}/$_booksDirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _indexFile() async {
    final root = await _rootDir();
    return File('${root.path}/$_indexName');
  }

  /// 书架列表（新→旧）。
  Future<List<ReaderBook>> list() async {
    final books = await _readIndex();
    books.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return books;
  }

  /// 读取一本 txt 的正文。
  Future<String> readContent(String id) async {
    final safe = _safeId(id);
    final dir = await _booksDir();
    final file = File('${dir.path}/$safe.txt');
    if (!await file.exists()) {
      throw const ReaderStoreException('这本书的正文文件不在了，请重新导入');
    }
    return file.readAsString(encoding: utf8);
  }

  /// 按远程文稿 id 查是否已经下载过。
  Future<ReaderBook?> findByRemoteId(String remoteId) async {
    if (remoteId.trim().isEmpty) return null;
    final books = await _readIndex();
    for (final book in books) {
      if (book.remoteId == remoteId) return book;
    }
    return null;
  }

  /// 已经下载过的远程文稿 id 集合（远程下载页一次取出，避免逐条查索引）。
  Future<Set<String>> remoteIds() async {
    final books = await _readIndex();
    return <String>{
      for (final book in books)
        if (book.remoteId.isNotEmpty) book.remoteId,
    };
  }

  /// 新增一本书。
  Future<ReaderBook> save({
    required String title,
    required String content,
    ReaderBookSource source = ReaderBookSource.local,
    String remoteId = '',
    String remoteKind = '',
  }) {
    return _locked(
      () => _saveUnlocked(
        title: title,
        content: content,
        source: source,
        remoteId: remoteId,
        remoteKind: remoteKind,
      ),
    );
  }

  Future<ReaderBook> _saveUnlocked({
    required String title,
    required String content,
    required ReaderBookSource source,
    required String remoteId,
    required String remoteKind,
  }) async {
    final clean = normalizeReaderText(content);
    if (clean.isEmpty) {
      throw const ReaderStoreException('txt 内容是空的');
    }
    final id = _newId();
    final now = DateTime.now();
    final book = ReaderBook(
      id: id,
      title: _cleanTitle(title),
      chars: readerCharCount(clean),
      source: source,
      remoteId: remoteId,
      remoteKind: remoteKind,
      createdAt: now,
      updatedAt: now,
    );
    final books = await _readIndex();
    books.insert(0, book);
    final dir = await _booksDir();
    await _writeAtomic(File('${dir.path}/$id.txt'), clean);
    await _writeIndex(books);
    return book;
  }

  /// 删除一本书（正文文件 + 索引）。
  Future<void> delete(String id) {
    return _locked(() async {
      final safe = _safeId(id);
      final books = await _readIndex();
      books.removeWhere((book) => book.id == safe);
      final dir = await _booksDir();
      final file = File('${dir.path}/$safe.txt');
      if (await file.exists()) {
        await file.delete();
      }
      await _writeIndex(books);
    });
  }

  /// 批量删除（书架多选删除）。一次写完索引，避免逐条删除时反复读写。
  Future<void> deleteMany(Iterable<String> ids) {
    return _locked(() async {
      final targets = <String>{for (final id in ids) _safeId(id)};
      if (targets.isEmpty) return;
      final books = await _readIndex();
      books.removeWhere((book) => targets.contains(book.id));
      final dir = await _booksDir();
      for (final id in targets) {
        final file = File('${dir.path}/$id.txt');
        if (await file.exists()) {
          await file.delete();
        }
      }
      await _writeIndex(books);
    });
  }

  /// 按给定顺序合并多本书，生成一本新书（来源标记为「合并」）。
  Future<ReaderBook> merge({
    required List<ReaderBook> books,
    required String title,
  }) {
    return _locked(() async {
      final parts = <({String title, String content})>[];
      for (final book in books) {
        final dir = await _booksDir();
        final file = File('${dir.path}/${_safeId(book.id)}.txt');
        if (!await file.exists()) continue;
        parts.add((
          title: book.title,
          content: await file.readAsString(encoding: utf8),
        ));
      }
      final merged = buildMergedReaderText(parts);
      if (merged.isEmpty) {
        throw const ReaderStoreException('选中的 txt 都没有正文，无法合并');
      }
      return _saveUnlocked(
        title: title,
        content: merged,
        source: ReaderBookSource.merged,
        remoteId: '',
        remoteKind: '',
      );
    });
  }

  /* ───────────── 内部读写 ───────────── */

  Future<List<ReaderBook>> _readIndex() async {
    final file = await _indexFile();
    if (!await file.exists()) {
      return _scanAndRebuild();
    }
    try {
      final raw = jsonDecode(await file.readAsString(encoding: utf8));
      if (raw is List) {
        return <ReaderBook>[
          for (final item in raw)
            if (item is Map)
              ReaderBook.fromJson(Map<String, dynamic>.from(item)),
        ].where((book) => book.id.isNotEmpty).toList();
      }
    } catch (_) {
      // 索引损坏：按正文文件重建，避免书架整页空白
    }
    return _scanAndRebuild();
  }

  Future<void> _writeIndex(List<ReaderBook> books) async {
    final file = await _indexFile();
    await _writeAtomic(
      file,
      jsonEncode(<Object?>[for (final book in books) book.toJson()]),
    );
  }

  /// 没有索引（或索引损坏）时扫描正文文件重建书目。
  Future<List<ReaderBook>> _scanAndRebuild() async {
    final dir = await _booksDir();
    final books = <ReaderBook>[];
    try {
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        if (!entity.path.toLowerCase().endsWith('.txt')) continue;
        final name = entity.uri.pathSegments.last;
        final id = name.substring(0, name.length - 4);
        if (!_idPattern.hasMatch(id)) continue;
        try {
          final content = await entity.readAsString(encoding: utf8);
          final stat = await entity.stat();
          final modified = stat.modified;
          books.add(
            ReaderBook(
              id: id,
              title: readerTitleFromFileName(name),
              chars: readerCharCount(content),
              source: ReaderBookSource.local,
              createdAt: modified,
              updatedAt: modified,
            ),
          );
        } catch (_) {
          // 单个坏文件不影响整个书架
        }
      }
    } catch (_) {
      // 目录读不了时返回空书架
    }
    books.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    try {
      await _writeIndex(books);
    } catch (_) {
      // 重建索引失败不阻塞阅读
    }
    return books;
  }

  Future<void> _writeAtomic(File target, String text) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    try {
      await tmp.rename(target.path);
    } on FileSystemException {
      if (await target.exists()) {
        await target.delete();
      }
      await tmp.rename(target.path);
    }
  }

  static final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,80}$');

  static String _safeId(String id) {
    final value = id.trim();
    if (!_idPattern.hasMatch(value)) {
      throw const ReaderStoreException('书目 id 不合法');
    }
    return value;
  }

  static String _cleanTitle(String title) {
    final value = title.trim();
    return value.isEmpty ? '未命名文稿' : value;
  }

  static String _newId() {
    final random = Random();
    return '${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}'
        '-${random.nextInt(0x7FFFFFFF).toRadixString(16)}';
  }
}
