import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/reader/reader_pagination.dart';

void main() {
  testWidgets('长文本分页后内容不丢，且每页都有内容', (tester) async {
    final text = List<String>.generate(
      300,
      (i) => '第$i段：这是一段用于分页测试的中文内容。',
    ).join('\n\n');

    final pages = paginateReaderText(
      text: text,
      style: const TextStyle(fontSize: 16, height: 1.9),
      maxWidth: 320,
      maxHeight: 480,
    );

    expect(pages.length, greaterThan(1));
    expect(pages.every((page) => page.trim().isNotEmpty), isTrue);

    // 分页只改变换行 / 空白，正文内容不应丢失。
    String compact(String value) => value.replaceAll(RegExp(r'\s+'), '');
    expect(compact(pages.join()), compact(text));
  });

  testWidgets('短文本只有一页', (tester) async {
    const text = '只有一句话。';
    final pages = paginateReaderText(
      text: text,
      style: const TextStyle(fontSize: 16, height: 1.9),
      maxWidth: 320,
      maxHeight: 480,
    );
    expect(pages, [text]);
  });

  testWidgets('空文本返回空列表', (tester) async {
    final pages = paginateReaderText(
      text: '   ',
      style: const TextStyle(fontSize: 16, height: 1.9),
      maxWidth: 320,
      maxHeight: 480,
    );
    expect(pages, isEmpty);
  });
}
