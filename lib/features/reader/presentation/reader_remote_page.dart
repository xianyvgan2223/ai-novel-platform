// lib/features/reader/presentation/reader_remote_page.dart
//
// 从电脑下载：通过局域网列出网页端「B站视频转文字」保存的文稿，
// 勾选后下载到手机书架，来源标记为「来自电脑」。

import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../data/reader_remote_client.dart';
import '../data/reader_store.dart';
import '../domain/reader_book.dart';
import 'reader_source_style.dart';

class ReaderRemotePage extends StatefulWidget {
  const ReaderRemotePage({super.key});

  @override
  State<ReaderRemotePage> createState() => _ReaderRemotePageState();
}

class _ReaderRemotePageState extends State<ReaderRemotePage> {
  final ReaderStore _store = ReaderStore();

  ReaderRemoteClient? _client;
  List<ReaderRemoteTranscript> _items = const <ReaderRemoteTranscript>[];
  List<ReaderRemoteFolder> _folders = const <ReaderRemoteFolder>[];
  final Set<String> _selected = <String>{};
  Set<String> _downloadedIds = <String>{};

  /// 'all' / '__none__' / 文件夹 id
  String _activeFolder = 'all';

  bool _connecting = true;
  bool _downloading = false;
  Object? _error;
  String _progress = '';

  @override
  void initState() {
    super.initState();
    _connect();
  }

  /// 当前文件夹下要展示的文稿。
  List<ReaderRemoteTranscript> get _visibleItems {
    if (_activeFolder == 'all') return _items;
    if (_activeFolder == '__none__') {
      return _items.where((item) => item.folderId.isEmpty).toList();
    }
    return _items.where((item) => item.folderId == _activeFolder).toList();
  }

  List<ReaderRemoteTranscript> get _selectable =>
      _visibleItems.where((item) => !_downloadedIds.contains(item.id)).toList();

  bool get _allSelected {
    final list = _selectable;
    return list.isNotEmpty && list.every((item) => _selected.contains(item.id));
  }

  Future<void> _connect({bool force = false}) async {
    setState(() {
      _connecting = true;
      _error = null;
      _progress = '正在查找电脑上的服务…';
    });
    try {
      final client = await ReaderRemoteClient.connect(
        force: force,
        onProgress: (message) {
          if (!mounted) return;
          setState(() => _progress = message);
        },
      );
      if (!mounted) return;
      setState(() => _progress = '正在读取文稿列表…');
      final items = await client.listTranscripts();
      // 文件夹是辅助筛选信息：旧版后端没有这个接口时仍允许下载文稿。
      List<ReaderRemoteFolder> folders;
      try {
        folders = await client.listFolders();
      } catch (_) {
        folders = const <ReaderRemoteFolder>[];
      }
      final downloaded = await _store.remoteIds();
      if (!mounted) return;
      setState(() {
        _client = client;
        _items = items;
        _folders = folders;
        _downloadedIds = downloaded;
        _selected.removeWhere(downloaded.contains);
        if (_activeFolder != 'all' &&
            _activeFolder != '__none__' &&
            !folders.any((folder) => folder.id == _activeFolder)) {
          _activeFolder = 'all';
        }
        _connecting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _connecting = false;
      });
    }
  }

  void _toggle(String id, bool checked) {
    setState(() {
      if (checked) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    });
  }

  void _toggleAll(bool checked) {
    setState(() {
      if (checked) {
        _selected.addAll(_selectable.map((item) => item.id));
      } else {
        _selected.clear();
      }
    });
  }

  void _selectFolder(String id) {
    if (_activeFolder == id) return;
    setState(() {
      _activeFolder = id;
      // 切换文件夹后清空勾选，避免把看不见的文稿一起下载。
      _selected.clear();
    });
  }

  String _folderLabel(String id) {
    if (_folders.isEmpty) return '';
    if (id.isEmpty) return '未分类';
    for (final folder in _folders) {
      if (folder.id == id) return folder.name;
    }
    return '';
  }

  Future<void> _downloadSelected() async {
    final client = _client;
    if (client == null || _selected.isEmpty || _downloading) return;
    final targets = _visibleItems
        .where((item) => _selected.contains(item.id))
        .toList();
    if (targets.isEmpty) return;

    setState(() {
      _downloading = true;
      _progress = '';
    });
    var ok = 0;
    var failed = 0;
    for (var i = 0; i < targets.length; i++) {
      final item = targets[i];
      if (!mounted) return;
      setState(() {
        _progress = '正在下载 ${i + 1}/${targets.length}：${item.displayTitle}';
      });
      try {
        final text = await client.fetchText(item.id);
        await _store.save(
          title: item.displayTitle,
          content: text,
          source: ReaderBookSource.remote,
          remoteId: item.id,
          remoteKind: item.kind,
        );
        ok++;
      } catch (_) {
        failed++;
      }
    }
    final downloaded = await _store.remoteIds();
    if (!mounted) return;
    setState(() {
      _downloadedIds = downloaded;
      _selected.clear();
      _downloading = false;
      _progress = '';
    });
    final message = failed == 0 ? '已下载 $ok 篇到书架' : '已下载 $ok 篇，$failed 篇失败（可重试）';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    if (ok > 0) {
      Navigator.of(context).pop(ok);
    }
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
          '从电脑下载',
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
            tooltip: '重新连接',
            icon: Icon(Icons.refresh_rounded, size: 20, color: p.textPrimary),
            onPressed: _connecting || _downloading
                ? null
                : () => _connect(force: true),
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
              const SizedBox(height: 18),
              Text(
                _progress.isEmpty ? '正在连接电脑…' : _progress,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '网页端「B站视频转文字」保存的文稿会出现在这里',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: p.textTertiary),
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
            ],
          ),
        ),
      );
    }
    final visible = _visibleItems;
    return Column(
      children: [
        _buildConnectionBar(context, p),
        _buildFolderBar(p),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.description_outlined,
                        size: 48,
                        color: p.textTertiary,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _items.isEmpty ? '电脑上还没有保存的文稿' : '这个文件夹里没有文稿',
                        style: TextStyle(fontSize: 13, color: p.textTertiary),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _items.isEmpty ? '先在网页端「B站视频转文字」提取并保存' : '换一个文件夹看看',
                        style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    12 + MediaQuery.paddingOf(context).bottom,
                  ),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) =>
                      _buildItem(context, p, visible[index]),
                ),
        ),
        if (_items.isNotEmpty) _buildBottomBar(context, p),
      ],
    );
  }

  Widget _buildConnectionBar(BuildContext context, AppPalette p) {
    final client = _client;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          Icon(Icons.lan_rounded, size: 16, color: p.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  client == null ? '已连接' : client.channelLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  client?.baseUrl ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: p.textTertiary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _activeFolder == 'all'
                ? '${_items.length} 条'
                : '${_visibleItems.length}/${_items.length} 条',
            style: TextStyle(fontSize: 11.5, color: p.textTertiary),
          ),
        ],
      ),
    );
  }

  /// 文稿文件夹快速筛选条（横向滚动，按文件夹定位）。
  Widget _buildFolderBar(AppPalette p) {
    if (_folders.isEmpty) return const SizedBox.shrink();
    var uncategorized = 0;
    final counts = <String, int>{};
    for (final item in _items) {
      if (item.folderId.isEmpty) {
        uncategorized++;
      } else {
        counts[item.folderId] = (counts[item.folderId] ?? 0) + 1;
      }
    }
    final entries = <({String id, String label, int count})>[
      (id: 'all', label: '全部', count: _items.length),
      if (uncategorized > 0)
        (id: '__none__', label: '未分类', count: uncategorized),
      for (final folder in _folders)
        (id: folder.id, label: folder.name, count: counts[folder.id] ?? 0),
    ];

    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final entry = entries[index];
          final selected = _activeFolder == entry.id;
          return InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: _downloading ? null : () => _selectFolder(entry.id),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? p.accentSoft : p.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: selected ? p.accent : p.border),
              ),
              child: Text(
                '${entry.label} ${entry.count}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? p.accent : p.textSecondary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildItem(
    BuildContext context,
    AppPalette p,
    ReaderRemoteTranscript item,
  ) {
    final downloaded = _downloadedIds.contains(item.id);
    final selected = _selected.contains(item.id);
    final summary = item.isSummary;
    final folder = _folderLabel(item.folderId);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: downloaded ? null : () => _toggle(item.id, !selected),
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 10, 12, 10),
          decoration: BoxDecoration(
            color: selected ? p.accentSoft : p.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                child: downloaded
                    ? Icon(
                        Icons.check_circle_rounded,
                        size: 20,
                        color: p.success,
                      )
                    : Checkbox(
                        value: selected,
                        onChanged: (value) => _toggle(item.id, value ?? false),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: summary ? p.accentSoft : p.surfaceMuted,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            item.kindLabel,
                            style: TextStyle(
                              fontSize: 9.5,
                              color: summary ? p.accent : p.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            item.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${item.chars} 字'
                      '${item.part.isNotEmpty ? ' · ${item.part}' : ''}'
                      '${folder.isNotEmpty ? ' · $folder' : ''}'
                      '${item.createdAt > 0 ? ' · ${readerFormatDate(item.createdTime)}' : ''}'
                      '${downloaded ? ' · 已在书架' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.textTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context, AppPalette p) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(top: BorderSide(color: p.border)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_downloading && _progress.isNotEmpty) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _progress,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.textTertiary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Checkbox(
                  value: _allSelected,
                  onChanged: _downloading || _selectable.isEmpty
                      ? null
                      : (value) => _toggleAll(value ?? false),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                GestureDetector(
                  onTap: _downloading || _selectable.isEmpty
                      ? null
                      : () => _toggleAll(!_allSelected),
                  child: Text(
                    '全选',
                    style: TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: FilledButton(
                      onPressed: _downloading || _selected.isEmpty
                          ? null
                          : _downloadSelected,
                      child: _downloading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text('下载选中（${_selected.length}）'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
