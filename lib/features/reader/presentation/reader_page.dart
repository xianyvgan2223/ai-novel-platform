// lib/features/reader/presentation/reader_page.dart
//
// 单本 txt 的阅读页：
// - 文本可选中复制；
// - 支持「滑动」与「翻页」两种阅读方式；
// - 阅读方式与字号统一放到右上角「阅读设置」页，正文页不再挂底部控制条；
// - 滑动模式把长文切成块后懒加载，翻页模式按可视区域计算分页。

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_palette.dart';
import '../data/reader_store.dart';
import '../domain/reader_book.dart';
import '../domain/reader_reading_settings.dart';
import '../reader_pagination.dart';
import '../reader_txt.dart';
import 'reader_settings_page.dart';

typedef _PageKey = ({
  double width,
  double height,
  double fontSize,
  int textLength,
});

class ReaderPage extends StatefulWidget {
  final ReaderBook book;

  const ReaderPage({super.key, required this.book});

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final ReaderStore _store = ReaderStore();
  final PageController _pageController = PageController();

  String? _content;
  List<String> _scrollBlocks = const <String>[];
  List<String> _pages = const <String>[];
  Object? _error;
  bool _loading = true;

  ReaderViewMode _mode = ReaderViewMode.scroll;
  double _fontSize = 17;
  int _pageIndex = 0;

  _PageKey? _pagesForKey;
  _PageKey? _pendingKey;
  int _paginationToken = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final content = await _store.readContent(widget.book.id);
      if (!mounted) return;
      setState(() {
        _content = content;
        _scrollBlocks = splitReaderTextIntoBlocks(content);
        _pages = const <String>[];
        _pagesForKey = null;
        _pendingKey = null;
        _pageIndex = 0;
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

  TextStyle _readingStyle(AppPalette p) => TextStyle(
    fontSize: _fontSize,
    height: 1.9,
    letterSpacing: 0.2,
    color: p.textPrimary,
  );

  void _applyFontSize(double size) {
    final next = size.clamp(kReaderMinFontSize, kReaderMaxFontSize).toDouble();
    if (next == _fontSize) return;
    setState(() {
      _fontSize = next;
      // 字号变化后翻页的 key 会变，下一次 build 自动重新分页。
      _pagesForKey = null;
    });
  }

  void _setMode(ReaderViewMode mode) {
    if (_mode == mode) return;
    setState(() => _mode = mode);
  }

  void _openSettings() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ReaderSettingsPage(
          mode: _mode,
          fontSize: _fontSize,
          onModeChanged: (mode) {
            if (!mounted) return;
            _setMode(mode);
          },
          onFontSizeChanged: (size) {
            if (!mounted) return;
            _applyFontSize(size);
          },
        ),
      ),
    );
  }

  Future<void> _copyAll() async {
    final content = _content;
    if (content == null || content.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已复制全文')));
  }

  void _schedulePagination(_PageKey key, double width, double height) {
    if (_pendingKey == key) return;
    _pendingKey = key;
    final token = ++_paginationToken;
    final style = _readingStyle(context.palette);
    final content = _content ?? '';

    // 等当前帧画完（先显示「正在分页」）再排版，避免切模式时整页卡住。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _paginationToken) return;
      final pages = paginateReaderText(
        text: content,
        style: style,
        maxWidth: width,
        maxHeight: height,
      );
      if (!mounted || token != _paginationToken) return;
      setState(() {
        _pages = pages;
        _pagesForKey = key;
        _pendingKey = null;
        _pageIndex = pages.isEmpty ? 0 : _pageIndex.clamp(0, pages.length - 1);
      });
      if (_pageController.hasClients && pages.isNotEmpty) {
        _pageController.jumpToPage(_pageIndex);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final book = widget.book;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(
          book.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15,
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
            tooltip: '复制全文',
            icon: Icon(Icons.copy_rounded, size: 18, color: p.textPrimary),
            onPressed: _content == null ? null : _copyAll,
          ),
          IconButton(
            tooltip: '阅读设置',
            icon: Icon(Icons.tune_rounded, size: 20, color: p.textPrimary),
            onPressed: _loading || _error != null ? null : _openSettings,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: p.border),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _buildError(context, p)
          : _buildReader(context, p),
    );
  }

  Widget _buildError(BuildContext context, AppPalette p) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 42, color: p.textTertiary),
            const SizedBox(height: 12),
            Text(
              '$_error',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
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

  Widget _buildReader(BuildContext context, AppPalette p) {
    if (_mode == ReaderViewMode.scroll) {
      return _buildScrollReader(context, p);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(1.0, constraints.maxWidth - 44);
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        // 底部留出悬浮页码 pill 与系统手势条的位置（正文左右各 22）。
        final height = math.max(1.0, constraints.maxHeight - 72 - bottomInset);
        final key = (
          width: width,
          height: height,
          fontSize: _fontSize,
          textLength: _content?.length ?? 0,
        );
        if (_pagesForKey != key) {
          _schedulePagination(key, width, height);
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 14),
                Text(
                  '正在分页…',
                  style: TextStyle(fontSize: 12, color: p.textTertiary),
                ),
              ],
            ),
          );
        }
        return Stack(
          children: [
            Positioned.fill(child: _buildPagedReader(p)),
            if (_pages.isNotEmpty)
              Positioned(
                left: 0,
                right: 0,
                bottom: 10 + bottomInset,
                child: Center(child: _buildPagePill(p)),
              ),
          ],
        );
      },
    );
  }

  Widget _buildScrollReader(BuildContext context, AppPalette p) {
    final style = _readingStyle(p);
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        22,
        18,
        22,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      // 每块单独 SelectableText：长文只排版可见块，选中复制也不用整篇 layout。
      itemCount: _scrollBlocks.length,
      itemBuilder: (context, index) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: SelectableText(
            _scrollBlocks[index],
            style: style,
            textAlign: TextAlign.left,
          ),
        );
      },
    );
  }

  Widget _buildPagedReader(AppPalette p) {
    final style = _readingStyle(p);
    if (_pages.isEmpty) {
      return Center(
        child: Text(
          '这篇 txt 没有可显示的内容',
          style: TextStyle(fontSize: 13, color: p.textTertiary),
        ),
      );
    }
    return PageView.builder(
      controller: _pageController,
      itemCount: _pages.length,
      onPageChanged: (index) {
        if (!mounted) return;
        setState(() => _pageIndex = index);
      },
      itemBuilder: (context, index) {
        return SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            22,
            16,
            22,
            56 + MediaQuery.paddingOf(context).bottom,
          ),
          child: SelectableText(
            _pages[index],
            style: style,
            textAlign: TextAlign.left,
          ),
        );
      },
    );
  }

  /// 翻页模式底部居中的悬浮页码：上一页 / 页码 / 下一页。
  ///
  /// 只是一个小胶囊，不再是整条控制栏；滑动模式不显示。
  Widget _buildPagePill(AppPalette p) {
    final total = _pages.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: p.border),
        boxShadow: p.isDark
            ? null
            : [
                BoxShadow(
                  color: p.shadow,
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '上一页',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            icon: Icon(
              Icons.chevron_left_rounded,
              size: 20,
              color: p.textSecondary,
            ),
            onPressed: _pageIndex > 0
                ? () => _pageController.previousPage(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                  )
                : null,
          ),
          Text(
            total == 0 ? '0 / 0' : '${_pageIndex + 1} / $total',
            style: TextStyle(
              fontSize: 11.5,
              color: p.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          IconButton(
            tooltip: '下一页',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            icon: Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: p.textSecondary,
            ),
            onPressed: total == 0 || _pageIndex >= total - 1
                ? null
                : () => _pageController.nextPage(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                  ),
          ),
        ],
      ),
    );
  }
}
