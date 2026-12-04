// lib/features/database/presentation/database_page.dart
//
// 数据库页：上传手机整库到电脑、查看电脑上的数据库备份、拉取覆盖本地。

import 'package:flutter/material.dart';

import '../../../core/config/app_version.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/widgets/settings_kit.dart';
import '../../novel_writing/shared/dialog_utils.dart';
import '../../sync/application/sync_service.dart';
import '../data/database_file_service.dart';
import '../data/database_snapshot_client.dart';
import '../domain/database_snapshot.dart';

class DatabasePage extends StatefulWidget {
  const DatabasePage({super.key});

  @override
  State<DatabasePage> createState() => _DatabasePageState();
}

class _DatabasePageState extends State<DatabasePage> {
  DatabaseSnapshotClient? _client;
  List<DatabaseSnapshot> _snapshots = const <DatabaseSnapshot>[];
  int _deepseekBytes = 0;
  int _novelBytes = 0;

  bool _connecting = true;
  String _progress = '';
  double? _percent;
  String _action = '';
  Object? _error;

  @override
  void initState() {
    super.initState();
    _loadLocalSizes();
    _connect();
  }

  /// 读取本地两个数据库文件的大小（主库 + WAL）。
  Future<void> _loadLocalSizes() async {
    try {
      final deepseek = await DatabaseFileService.localSizeBytes(
        DatabaseFileService.deepseek,
      );
      final novel = await DatabaseFileService.localSizeBytes(
        DatabaseFileService.novel,
      );
      if (!mounted) return;
      setState(() {
        _deepseekBytes = deepseek;
        _novelBytes = novel;
      });
    } catch (_) {
      // 读不到大小不影响上传 / 拉取
    }
  }

  Future<void> _connect({bool force = false}) async {
    setState(() {
      _connecting = true;
      _error = null;
      _progress = '正在查找电脑…';
      _percent = null;
    });
    try {
      final client = await DatabaseSnapshotClient.connect(
        force: force,
        onProgress: (message) {
          if (!mounted) return;
          setState(() => _progress = message);
        },
      );
      if (!mounted) return;
      setState(() => _progress = '正在读取数据库列表…');
      final snapshots = await client.list();
      if (!mounted) return;
      setState(() {
        _client = client;
        _snapshots = snapshots;
        _connecting = false;
        _progress = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _connecting = false;
        _progress = '';
      });
    }
  }

  Future<void> _refreshList() async {
    final client = _client;
    if (client == null) {
      await _connect(force: true);
      return;
    }
    setState(() {
      _action = 'refresh';
      _progress = '正在刷新…';
    });
    try {
      final snapshots = await client.list();
      if (!mounted) return;
      setState(() => _snapshots = snapshots);
    } catch (e) {
      if (mounted) _showMessage('刷新失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _action = '';
          _progress = '';
        });
      }
    }
  }

  Future<void> _upload(String db) async {
    final client = _client;
    if (client == null || _action.isNotEmpty) return;
    final label = db == DatabaseFileService.novel ? 'novel.db' : 'deepseek.db';
    final fileName = await _askUploadName(db);
    if (fileName == null || !mounted) return;

    setState(() {
      _action = 'upload-$db';
      _progress = '正在读取 $label…';
      _percent = null;
    });
    try {
      final bytes = await DatabaseFileService.readBytes(db);
      if (!mounted) return;
      setState(() => _progress = '正在上传 $label…');
      await client.upload(
        db: db,
        fileName: fileName,
        bytes: bytes,
        deviceName: '我的手机',
        appVersion: kAppVersion,
        onProgress: (sent, total) {
          if (!mounted || total <= 0) return;
          setState(() => _percent = (sent / total).clamp(0, 1).toDouble());
        },
      );
      if (!mounted) return;
      await Future.wait([_refreshList(), _loadLocalSizes()]);
      if (!mounted) return;
      _showMessage('已上传 $label');
    } catch (e) {
      if (!mounted) return;
      _showMessage('上传失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _action = '';
          _progress = '';
          _percent = null;
        });
      }
    }
  }

  Future<void> _pull(DatabaseSnapshot snapshot) async {
    final client = _client;
    if (client == null || _action.isNotEmpty) return;
    final ok = await _confirm(
      title: '拉取 ${snapshot.dbLabel}',
      content:
          '拉取「${snapshot.fileName}」会覆盖手机当前的 ${snapshot.dbLabel}。\n'
          '导入完成后需要重启 App 才能确保所有页面读取新数据。继续？',
      confirmText: '拉取并覆盖',
      danger: true,
    );
    if (ok != true) return;

    setState(() {
      _action = 'pull-${snapshot.id}';
      _progress = '正在下载 ${snapshot.fileName}…';
      _percent = null;
    });
    try {
      final bytes = await client.download(
        snapshot.id,
        onProgress: (received, total) {
          if (!mounted || total <= 0) return;
          setState(() => _percent = (received / total).clamp(0, 1).toDouble());
        },
      );
      if (!mounted) return;
      setState(() {
        _progress = '正在导入 ${snapshot.dbLabel}…';
        _percent = null;
      });
      final error = await DatabaseFileService.importBytes(snapshot.db, bytes);
      if (!mounted) return;
      if (error != null) {
        _showMessage(error, error: true);
      } else {
        await _loadLocalSizes();
        if (!mounted) return;
        _showMessage('已拉取 ${snapshot.dbLabel}，请重启应用生效');
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage('拉取失败：$e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _action = '';
          _progress = '';
          _percent = null;
        });
      }
    }
  }

  /// 上传前询问数据库名称；留空使用默认名称。
  Future<String?> _askUploadName(String db) async {
    final label = db == DatabaseFileService.novel ? 'novel.db' : 'deepseek.db';
    final defaultName = '${db}_${_stamp()}.db';
    final nameCtrl = TextEditingController();
    final p = context.palette;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          '上传 $label',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '给这份数据库起个名字（可选）。电脑端和手机端都会显示这个名字。',
              style: TextStyle(
                fontSize: 13,
                height: 1.6,
                color: p.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: nameCtrl,
              autofocus: true,
              maxLength: 60,
              style: TextStyle(fontSize: 13, color: p.textPrimary),
              decoration: InputDecoration(
                labelText: '数据库名称',
                hintText: '例如：换手机前的备份',
                counterText: '',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: p.borderStrong),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: p.borderStrong),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: p.accent),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '不填写则使用：$defaultName',
              style: TextStyle(fontSize: 11.5, color: p.textTertiary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => closeDialogSafely(dialogContext, result: null),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => closeDialogSafely(
              dialogContext,
              result: _normalizeUploadName(nameCtrl.text, defaultName),
            ),
            child: const Text('上传'),
          ),
        ],
      ),
    );
    // 弹窗退场动画结束前释放会让仍挂载的 TextField 用到已释放的控制器。
    scheduleControllerDispose(nameCtrl);
    return result;
  }

  static String _normalizeUploadName(String raw, String fallback) {
    var name = raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    while (name.endsWith('.') || name.endsWith(' ')) {
      name = name.substring(0, name.length - 1);
    }
    if (name.isEmpty) return fallback;
    if (name.length > 60) name = name.substring(0, 60).trim();
    if (!name.toLowerCase().endsWith('.db')) name = '$name.db';
    return name;
  }

  Future<bool?> _confirm({
    required String title,
    required String content,
    required String confirmText,
    bool danger = false,
  }) {
    final p = context.palette;
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        content: Text(
          content,
          style: TextStyle(fontSize: 13, height: 1.6, color: p.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: danger ? p.danger : p.accent,
            ),
            child: Text(confirmText),
          ),
        ],
      ),
    );
  }

  Future<void> _openConnectionSettings() async {
    final urlCtrl = TextEditingController(text: await SyncService.getBaseUrl());
    final tokenCtrl = TextEditingController(text: await SyncService.getToken());
    if (!mounted) {
      urlCtrl.dispose();
      tokenCtrl.dispose();
      return;
    }
    final p = context.palette;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          '连接设置',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: urlCtrl,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                labelText: '电脑地址',
                hintText: '留空则自动查找，如 http://192.168.1.10:3210',
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: tokenCtrl,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                labelText: '访问令牌',
                hintText: '电脑端没开启鉴权可留空',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('保存并重连'),
          ),
        ],
      ),
    );
    if (saved == true) {
      final url = urlCtrl.text.trim();
      if (url.isNotEmpty) {
        await SyncService.setBaseUrl(url);
      }
      await SyncService.setToken(tokenCtrl.text);
    }
    urlCtrl.dispose();
    tokenCtrl.dispose();
    if (saved == true && mounted) {
      await _connect(force: true);
    }
  }

  void _showMessage(String message, {bool error = false}) {
    if (!mounted) return;
    final p = context.palette;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: error ? p.danger : null,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  static String _stamp() {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}'
        '_${two(now.hour)}${two(now.minute)}';
  }

  static String _sizeText(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  static String _localSizeSuffix(int bytes) =>
      bytes <= 0 ? ' · 尚未创建' : ' · ${_sizeText(bytes)}';

  static String _timeText(DateTime time) {
    if (time.millisecondsSinceEpoch <= 0) return '';
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(
          '数据库',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 18,
            color: p.textPrimary,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: Icon(Icons.refresh_rounded, size: 20, color: p.textPrimary),
            onPressed: _connecting || _action.isNotEmpty ? null : _refreshList,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: p.border),
        ),
      ),
      body: _buildBody(context, p),
    );
  }

  Widget _buildBody(BuildContext context, AppPalette p) {
    if (_connecting) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                _progress.isEmpty ? '正在连接电脑…' : _progress,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off_rounded, size: 46, color: p.textTertiary),
              const SizedBox(height: 14),
              Text(
                '$_error',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.7,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.tonal(
                onPressed: () => _connect(force: true),
                child: const Text('重新查找电脑'),
              ),
              TextButton(
                onPressed: _openConnectionSettings,
                child: const Text('连接设置'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        kSettingsCardMarginH,
        8,
        kSettingsCardMarginH,
        28 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        const SettingsSectionHeader(
          icon: Icons.lan_rounded,
          title: '连接',
          subtitle: '通过局域网 / USB 连接电脑',
          isFirst: true,
        ),
        SettingsCard(children: [_buildConnectionRow(p)]),
        const SettingsSectionHeader(
          icon: Icons.upload_rounded,
          title: '上传当前数据库',
          subtitle: '把手机整库上传到电脑保存',
        ),
        SettingsCard(
          children: [
            SettingsActionRow(
              icon: Icons.storage_rounded,
              iconColor: p.textPrimary,
              softColor: p.surfaceMuted,
              title: '上传 deepseek.db',
              subtitle: _action == 'upload-deepseek' && _progress.isNotEmpty
                  ? _progress
                  : '主数据库：对话、大纲、阅读等${_localSizeSuffix(_deepseekBytes)}',
              onTap: _action.isNotEmpty ? () {} : () => _upload('deepseek'),
            ),
            SettingsActionRow(
              icon: Icons.videogame_asset_rounded,
              iconColor: p.textPrimary,
              softColor: p.surfaceMuted,
              title: '上传 novel.db',
              subtitle: _action == 'upload-novel' && _progress.isNotEmpty
                  ? _progress
                  : '游戏模块数据库${_localSizeSuffix(_novelBytes)}',
              onTap: _action.isNotEmpty ? () {} : () => _upload('novel'),
            ),
          ],
        ),
        if (_action.isNotEmpty && _progress.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _progress,
                  style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                ),
                if (_percent != null) ...[
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: _percent,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ],
              ],
            ),
          ),
        const SettingsSectionHeader(
          icon: Icons.cloud_download_rounded,
          title: '电脑上的数据库',
          subtitle: '点击「拉取」会覆盖手机本地对应的数据库',
        ),
        if (_snapshots.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 30),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(kSettingsCardRadius),
              border: Border.all(color: p.border),
            ),
            child: Column(
              children: [
                Icon(Icons.storage_outlined, size: 42, color: p.textTertiary),
                const SizedBox(height: 10),
                Text(
                  '电脑上还没有数据库备份',
                  style: TextStyle(fontSize: 13, color: p.textTertiary),
                ),
                const SizedBox(height: 4),
                Text(
                  '先在上面上传一份当前数据库',
                  style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                ),
              ],
            ),
          )
        else
          for (final snapshot in _snapshots)
            _buildSnapshotRow(context, p, snapshot),
      ],
    );
  }

  Widget _buildConnectionRow(AppPalette p) {
    final client = _client;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Row(
        children: [
          Icon(Icons.lan_rounded, size: 18, color: p.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  client?.channelLabel ?? '未连接',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  client?.baseUrl ?? '还没有找到电脑',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _action.isNotEmpty ? null : _openConnectionSettings,
            child: const Text('连接设置'),
          ),
        ],
      ),
    );
  }

  Widget _buildSnapshotRow(
    BuildContext context,
    AppPalette p,
    DatabaseSnapshot snapshot,
  ) {
    final pulling = _action == 'pull-${snapshot.id}';
    final meta = <String>[
      snapshot.dbLabel,
      snapshot.deviceName.isEmpty ? snapshot.deviceId : snapshot.deviceName,
      _sizeText(snapshot.size),
      if (_timeText(snapshot.uploadedTime).isNotEmpty)
        _timeText(snapshot.uploadedTime),
    ].where((value) => value.isNotEmpty).join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.border),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: p.surfaceMuted,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                snapshot.db == 'novel'
                    ? Icons.videogame_asset_rounded
                    : Icons.storage_rounded,
                size: 18,
                color: p.textSecondary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    snapshot.fileName.isEmpty
                        ? snapshot.dbLabel
                        : snapshot.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.textTertiary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 34,
              child: OutlinedButton(
                onPressed: _action.isNotEmpty ? null : () => _pull(snapshot),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                ),
                child: pulling
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('拉取', style: TextStyle(fontSize: 12.5)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
