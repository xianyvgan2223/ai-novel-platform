// lib/features/reader/presentation/reader_page.dart
//
// 单本 txt 的阅读页：只读、可调字号、可复制全文。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_palette.dart';
import '../data/reader_store.dart';
import '../domain/reader_book.dart';
import 'reader_source_style.dart';

class ReaderPage extends StatefulWidget {
  final ReaderBook book;

  const ReaderPage({super.key, required this.book});

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final ReaderStore _store = ReaderStore();

  String? _content;
  Object? _error;
  bool _loading = true;
  double _fontSize = 17;

  @override
  void initState() {
    super.initState();
    _load();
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

  Future<void> _copyAll() async {
    final content = _content;
    if (content == null || content.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已复制全文')));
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
          PopupMenuButton<double>(
            tooltip: '字号',
            icon: Icon(Icons.format_size, size: 20, color: p.textPrimary),
            onSelected: (value) => setState(() => _fontSize = value),
            itemBuilder: (context) => [
              for (final option in const <({String label, double size})>[
                (label: '小', size: 15.5),
                (label: '标准', size: 17),
                (label: '大', size: 19),
                (label: '特大', size: 22),
              ])
                PopupMenuItem<double>(
                  value: option.size,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          option.label,
                          style: TextStyle(fontSize: 13, color: p.textPrimary),
                        ),
                      ),
                      if (_fontSize == option.size)
                        Icon(Icons.check, size: 16, color: p.accent),
                    ],
                  ),
                ),
            ],
          ),
          IconButton(
            tooltip: '复制全文',
            icon: Icon(Icons.copy_rounded, size: 18, color: p.textPrimary),
            onPressed: _content == null ? null : _copyAll,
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
          : _buildContent(context, p),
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

  Widget _buildContent(BuildContext context, AppPalette p) {
    final content = _content ?? '';
    final sourceColor = readerSourceColor(context, widget.book.source);
    final sourceSoft = readerSourceSoftColor(context, widget.book.source);
    return Scrollbar(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          22,
          18,
          22,
          28 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: sourceSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    readerSourceIcon(widget.book.source),
                    size: 16,
                    color: sourceColor,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${widget.book.sourceLabel} · ${widget.book.chars} 字',
                    style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              content,
              style: TextStyle(
                fontSize: _fontSize,
                height: 1.9,
                letterSpacing: 0.2,
                color: p.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
