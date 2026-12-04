// lib/features/reader/presentation/reader_library_page.dart
//
// 「阅读」入口：书架 + 导入本地 txt + 从电脑下载 + 合并 txt。
//
// 来源图标（书架每行左侧）用于区分：
//   本地导入 = 手机图标，来自电脑 = 下载图标，App 内合并 = 合并图标。

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/utils/txt_codec.dart';
import '../../../core/widgets/settings_kit.dart';
import '../data/reader_store.dart';
import '../domain/reader_book.dart';
import '../reader_txt.dart';
import 'reader_merge_page.dart';
import 'reader_page.dart';
import 'reader_remote_page.dart';
import 'reader_source_style.dart';

class ReaderLibraryPage extends StatefulWidget {
  const ReaderLibraryPage({super.key});

  @override
  State<ReaderLibraryPage> createState() => _ReaderLibraryPageState();
}

class _ReaderLibraryPageState extends State<ReaderLibraryPage> {
  final ReaderStore _store = ReaderStore();

  List<ReaderBook> _books = const <ReaderBook>[];
  final Set<String> _selected = <String>{};

  bool _loading = true;
  bool _importing = false;
  bool _selecting = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool showLoading = true}) async {
    if (mounted) {
      setState(() {
        if (showLoading) _loading = true;
        _error = null;
      });
    }
    try {
      final books = await _store.list();
      if (!mounted) return;
      setState(() {
        _books = books;
        _selected.removeWhere((id) => !books.any((book) => book.id == id));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// 从手机里选一个或多个 txt 导入书架。
  Future<void> _importLocal() async {
    if (_importing) return;
    final result = await FilePicker.pickFiles(
      dialogTitle: '选择要阅读的 txt',
      type: FileType.custom,
      allowedExtensions: const <String>['txt'],
      allowMultiple: true,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    setState(() => _importing = true);
    var ok = 0;
    final failures = <String>[];
    for (final file in result.files) {
      try {
        var bytes = file.bytes;
        final path = file.path;
        if (bytes == null && path != null) {
          bytes = await File(path).readAsBytes();
        }
        if (bytes == null) {
          failures.add('${file.name}：无法读取文件');
          continue;
        }
        final content = normalizeReaderText(decodeTxtBytes(bytes));
        if (content.isEmpty) {
          failures.add('${file.name}：内容是空的');
          continue;
        }
        await _store.save(
          title: readerTitleFromFileName(file.name),
          content: content,
        );
        ok++;
      } catch (e) {
        failures.add('${file.name}：$e');
      }
    }
    if (!mounted) return;
    setState(() => _importing = false);
    await _load(showLoading: false);
    if (!mounted) return;
    if (failures.isEmpty) {
      _showMessage('已导入 $ok 个 txt 到书架');
    } else {
      _showMessage('已导入 $ok 个，${failures.length} 个失败：${failures.first}');
    }
  }

  Future<void> _openRemote() async {
    if (_importing) return;
    final downloaded = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(builder: (_) => const ReaderRemotePage()),
    );
    if (downloaded == null || downloaded <= 0 || !mounted) return;
    await _load(showLoading: false);
  }

  /// 进入多选模式；[initialId] 用于从长按某一本直接带选中状态进入。
  void _startSelecting({String? initialId}) {
    setState(() {
      _selecting = true;
      _selected.clear();
      if (initialId != null) _selected.add(initialId);
    });
  }

  void _startMerge() {
    if (_books.length < 2) {
      _showMessage('书架里至少要有 2 个 txt 才能合并');
      return;
    }
    _startSelecting();
  }

  void _cancelSelect() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  Future<void> _nextMergeStep() async {
    final books = _books.where((book) => _selected.contains(book.id)).toList();
    if (books.length < 2) {
      _showMessage('至少选择 2 个 txt 才能合并');
      return;
    }
    final merged = await Navigator.of(context).push<ReaderBook>(
      MaterialPageRoute<ReaderBook>(
        builder: (_) => ReaderMergePage(books: books),
      ),
    );
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
    if (merged == null) return;
    await _load(showLoading: false);
    if (!mounted) return;
    await _openBook(merged);
  }

  Future<void> _openBook(ReaderBook book) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => ReaderPage(book: book)),
    );
    if (!mounted) return;
    await _load(showLoading: false);
  }

  /// 批量删除选中的 txt。
  Future<void> _deleteSelected() async {
    final books = _books.where((book) => _selected.contains(book.id)).toList();
    if (books.isEmpty) return;
    final p = context.palette;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          '删除 ${books.length} 个 txt',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        content: Text(
          '确定要从书架删除这 ${books.length} 个 txt 吗？\n只删除手机里的副本，不影响电脑上的文稿。',
          style: TextStyle(fontSize: 13, height: 1.6, color: p.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: p.danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _store.deleteMany(books.map((book) => book.id));
      _showMessage('已删除 ${books.length} 个 txt');
    } catch (e) {
      _showMessage('删除失败：$e');
      return;
    }
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
    await _load(showLoading: false);
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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
          _selecting ? '多选 txt' : '阅读',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        leading: IconButton(
          icon: Icon(
            _selecting ? Icons.close_rounded : Icons.arrow_back_ios_new_rounded,
            size: 18,
            color: p.textPrimary,
          ),
          onPressed: _selecting
              ? _cancelSelect
              : () => Navigator.of(context).pop(),
        ),
        actions: _selecting
            ? [
                TextButton(
                  onPressed: () {
                    setState(() {
                      final all = _books.map((book) => book.id).toSet();
                      if (_selected.length == all.length) {
                        _selected.clear();
                      } else {
                        _selected
                          ..clear()
                          ..addAll(all);
                      }
                    });
                  },
                  child: Text(
                    _selected.length == _books.length ? '清空' : '全选',
                    style: TextStyle(fontSize: 13, color: p.accent),
                  ),
                ),
              ]
            : [
                IconButton(
                  tooltip: '多选',
                  icon: Icon(
                    Icons.checklist_rounded,
                    size: 20,
                    color: p.textPrimary,
                  ),
                  onPressed: _books.isEmpty ? null : () => _startSelecting(),
                ),
              ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: p.border),
        ),
      ),
      body: _buildBody(context, p),
      bottomNavigationBar: _selecting ? _buildSelectionBar(context, p) : null,
    );
  }

  Widget _buildBody(BuildContext context, AppPalette p) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 44, color: p.textTertiary),
              const SizedBox(height: 12),
              Text(
                '$_error',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: p.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (!_selecting) ...[
          const SettingsSectionHeader(
            icon: Icons.menu_book_rounded,
            title: '获取文稿',
            subtitle: '导入手机里的 txt、从电脑下载，或在 App 内合并',
            isFirst: true,
          ),
          SettingsCard(
            children: [
              SettingsActionRow(
                icon: Icons.file_open_outlined,
                iconColor: p.textPrimary,
                softColor: p.surfaceMuted,
                title: '导入本地 txt',
                subtitle: '从手机里选择一个或多个 txt 加入书架',
                onTap: _importing ? () {} : _importLocal,
              ),
              SettingsActionRow(
                icon: Icons.cloud_download_outlined,
                iconColor: p.textPrimary,
                softColor: p.surfaceMuted,
                title: '从电脑下载',
                subtitle: '局域网 / USB 读取网页端「B站视频转文字」保存的文稿',
                onTap: _importing ? () {} : _openRemote,
              ),
              SettingsActionRow(
                icon: Icons.call_merge_rounded,
                iconColor: p.textPrimary,
                softColor: p.surfaceMuted,
                title: '合并 txt',
                subtitle: '把多本 txt 按顺序拼成一本新的合集',
                onTap: _startMerge,
              ),
            ],
          ),
        ] else
          Container(
            margin: const EdgeInsets.only(top: 6, bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.accentSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 15, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '勾选要操作的 txt，可批量合并（至少 2 个）或删除',
                    style: TextStyle(fontSize: 11.5, color: p.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
          child: Row(
            children: [
              Text(
                '我的书架',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.6,
                  color: p.textTertiary,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${_books.length}',
                style: TextStyle(fontSize: 11.5, color: p.textTertiary),
              ),
              const Spacer(),
              if (!_selecting && _books.isNotEmpty)
                Text(
                  '长按可多选',
                  style: TextStyle(fontSize: 10.5, color: p.textTertiary),
                ),
            ],
          ),
        ),
        if (_books.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Column(
              children: [
                Icon(
                  Icons.auto_stories_outlined,
                  size: 56,
                  color: p.textTertiary,
                ),
                const SizedBox(height: 14),
                Text(
                  '书架还是空的',
                  style: TextStyle(fontSize: 13.5, color: p.textTertiary),
                ),
                const SizedBox(height: 6),
                Text(
                  '导入本地 txt，或从电脑下载 B站转文字文稿',
                  style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                ),
              ],
            ),
          )
        else
          for (final book in _books) _buildBookRow(context, p, book),
      ],
    );
  }

  Widget _buildBookRow(BuildContext context, AppPalette p, ReaderBook book) {
    final selected = _selected.contains(book.id);
    final sourceColor = readerSourceColor(context, book.source);
    final sourceSoft = readerSourceSoftColor(context, book.source);
    final meta = <String>[
      '${book.chars} 字',
      book.sourceLabel,
      if (readerFormatDate(book.createdAt).isNotEmpty)
        readerFormatDate(book.createdAt),
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _selecting
              ? () {
                  setState(() {
                    if (selected) {
                      _selected.remove(book.id);
                    } else {
                      _selected.add(book.id);
                    }
                  });
                }
              : () => _openBook(book),
          onLongPress: _selecting
              ? null
              : () => _startSelecting(initialId: book.id),
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 12, 12, 12),
            decoration: BoxDecoration(
              color: selected ? p.accentSoft : p.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? p.accent : p.border),
            ),
            child: Row(
              children: [
                if (_selecting) ...[
                  Checkbox(
                    value: selected,
                    onChanged: (value) {
                      setState(() {
                        if (value == true) {
                          _selected.add(book.id);
                        } else {
                          _selected.remove(book.id);
                        }
                      });
                    },
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  const SizedBox(width: 2),
                ],
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: sourceSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    readerSourceIcon(book.source),
                    size: 18,
                    color: sourceColor,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: book.isRemote ? p.accent : p.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (!_selecting)
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: p.textTertiary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionBar(BuildContext context, AppPalette p) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(top: BorderSide(color: p.border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '已选 ${_selected.length} 个',
                style: TextStyle(fontSize: 12.5, color: p.textSecondary),
              ),
            ),
            SizedBox(
              height: 36,
              child: OutlinedButton(
                onPressed: _selected.isEmpty ? null : _deleteSelected,
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.danger,
                  side: BorderSide(
                    color: _selected.isEmpty
                        ? p.border
                        : p.danger.withValues(alpha: 0.45),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('删除', style: TextStyle(fontSize: 12.5)),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 36,
              child: FilledButton(
                onPressed: _selected.length < 2 ? null : _nextMergeStep,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(
                  _selected.length < 2 ? '合并' : '合并（${_selected.length}）',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
