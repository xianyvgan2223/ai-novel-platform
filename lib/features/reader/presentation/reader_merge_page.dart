// lib/features/reader/presentation/reader_merge_page.dart
//
// 合并多本 txt：确认顺序与合集名称，按顺序拼成一本新书。

import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../data/reader_store.dart';
import '../domain/reader_book.dart';
import '../reader_txt.dart';
import 'reader_source_style.dart';

class ReaderMergePage extends StatefulWidget {
  final List<ReaderBook> books;

  const ReaderMergePage({super.key, required this.books});

  @override
  State<ReaderMergePage> createState() => _ReaderMergePageState();
}

class _ReaderMergePageState extends State<ReaderMergePage> {
  final ReaderStore _store = ReaderStore();
  late final TextEditingController _titleCtrl;
  late List<ReaderBook> _order;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _order = List<ReaderBook>.of(widget.books);
    _titleCtrl = TextEditingController(
      text: defaultReaderMergeTitle(DateTime.now()),
    );
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_order.length < 2) {
      _showMessage('至少需要 2 个 txt 才能合并');
      return;
    }
    setState(() => _saving = true);
    try {
      final title = _titleCtrl.text.trim();
      final book = await _store.merge(
        books: _order,
        title: title.isEmpty ? defaultReaderMergeTitle(DateTime.now()) : title,
      );
      if (!mounted) return;
      Navigator.of(context).pop(book);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMessage('合并失败：$e');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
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
          '合并 txt',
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
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: p.border),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: TextField(
              controller: _titleCtrl,
              maxLines: 1,
              style: TextStyle(fontSize: 14, color: p.textPrimary),
              decoration: InputDecoration(
                labelText: '合集名称',
                labelStyle: TextStyle(fontSize: 12, color: p.textTertiary),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 13,
                ),
                filled: true,
                fillColor: p.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: p.borderStrong),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: p.borderStrong),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: p.accent),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 14, color: p.textTertiary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '按下面的顺序拼接，可拖动右侧手柄调整',
                    style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                  ),
                ),
                Text(
                  '共 ${_order.length} 篇',
                  style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                ),
              ],
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                12 + MediaQuery.paddingOf(context).bottom,
              ),
              buildDefaultDragHandles: false,
              itemCount: _order.length,
              onReorderItem: (oldIndex, newIndex) {
                setState(() {
                  final moved = _order.removeAt(oldIndex);
                  _order.insert(newIndex, moved);
                });
              },
              itemBuilder: (context, index) {
                final book = _order[index];
                return _MergeRow(
                  key: ValueKey(book.id),
                  index: index,
                  book: book,
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              decoration: BoxDecoration(
                color: p.surface,
                border: Border(top: BorderSide(color: p.border)),
              ),
              child: SizedBox(
                width: double.infinity,
                height: 44,
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text('合并并保存（${_order.length} 篇）'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MergeRow extends StatelessWidget {
  final int index;
  final ReaderBook book;

  const _MergeRow({super.key, required this.index, required this.book});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: Text(
              '${index + 1}',
              style: TextStyle(fontSize: 11.5, color: p.textTertiary),
            ),
          ),
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: readerSourceSoftColor(context, book.source),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              readerSourceIcon(book.source),
              size: 16,
              color: readerSourceColor(context, book.source),
            ),
          ),
          const SizedBox(width: 10),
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
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${book.chars} 字 · ${book.sourceLabel}',
                  style: TextStyle(fontSize: 11, color: p.textTertiary),
                ),
              ],
            ),
          ),
          ReorderableDragStartListener(
            index: index,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(Icons.drag_handle, size: 20, color: p.textTertiary),
            ),
          ),
        ],
      ),
    );
  }
}
