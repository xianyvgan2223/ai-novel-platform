import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/core/utils/txt_codec.dart';
import 'package:deepseekapp/features/reader/reader_txt.dart';

void main() {
  Uint8List utf16Bytes(
    String text, {
    required bool littleEndian,
    bool withBom = true,
  }) {
    final bytes = <int>[];
    if (withBom) {
      bytes.addAll(littleEndian ? const [0xFF, 0xFE] : const [0xFE, 0xFF]);
    }
    for (final unit in text.codeUnits) {
      if (littleEndian) {
        bytes.add(unit & 0xFF);
        bytes.add((unit >> 8) & 0xFF);
      } else {
        bytes.add((unit >> 8) & 0xFF);
        bytes.add(unit & 0xFF);
      }
    }
    return Uint8List.fromList(bytes);
  }

  group('decodeTxtBytes', () {
    test('UTF-8 BOM / UTF-16LE / UTF-16BE 都能读', () {
      const text = '第一章 起点\n第二段';
      expect(decodeTxtBytes(<int>[...kTxtUtf8Bom, ...utf8.encode(text)]), text);
      expect(decodeTxtBytes(utf16Bytes(text, littleEndian: true)), text);
      expect(decodeTxtBytes(utf16Bytes(text, littleEndian: false)), text);
    });

    test('空文件抛可读错误', () {
      expect(
        () => decodeTxtBytes(const <int>[]),
        throwsA(
          isA<TxtDecodeException>().having(
            (e) => e.message,
            'message',
            contains('空'),
          ),
        ),
      );
    });

    test('非法 UTF-8 抛编码提示', () {
      expect(
        () => decodeTxtBytes(const <int>[0xC3, 0x28]),
        throwsA(
          isA<TxtDecodeException>().having(
            (e) => e.message,
            'message',
            contains('UTF-8'),
          ),
        ),
      );
    });
  });

  group('正文规范化与计数', () {
    test('去 BOM、CRLF 转 LF、去首尾空白', () {
      expect(normalizeReaderText('\uFEFF  第一行\r\n第二行\r第三行  '), '第一行\n第二行\n第三行');
    });

    test('按 Unicode 码点计数', () {
      expect(readerCharCount('中文😀'), 3);
    });
  });

  group('书名', () {
    test('去掉路径与 .txt 后缀', () {
      expect(readerTitleFromFileName('下载/《测试》.txt'), '《测试》');
      expect(readerTitleFromFileName('  README.TXT '), 'README');
      expect(readerTitleFromFileName('.txt'), '未命名文稿');
      expect(readerTitleFromFileName('   '), '未命名文稿');
    });

    test('合并默认书名', () {
      expect(
        defaultReaderMergeTitle(DateTime(2026, 12, 4, 18, 3)),
        '合并-20261204-1803',
      );
    });
  });

  group('合并正文', () {
    test('按顺序拼接，带【标题】与分隔线', () {
      final merged = buildMergedReaderText([
        (title: '第一篇', content: '内容一'),
        (title: '第二篇', content: '内容二'),
      ]);
      expect(merged, '【第一篇】\n内容一$kReaderMergeSeparator【第二篇】\n内容二');
    });

    test('空内容跳过；全空返回空串', () {
      expect(
        buildMergedReaderText([
          (title: '空', content: '   '),
          (title: '有', content: '正文'),
        ]),
        '【有】\n正文',
      );
      expect(buildMergedReaderText([(title: '空', content: '')]), '');
    });
  });

  group('长文切块', () {
    test('相邻小段合并到限制以内，内容不丢', () {
      final text = List<String>.generate(10, (i) => '第$i段内容').join('\n\n');
      final blocks = splitReaderTextIntoBlocks(text, maxChars: 30);
      expect(blocks.length, greaterThan(1));
      for (final block in blocks) {
        expect(block.length, lessThanOrEqualTo(30));
      }
      expect(blocks.join('\n\n'), text);
    });

    test('超长单段在句末继续切开', () {
      final text = '这是一句测试。' * 100;
      final blocks = splitReaderTextIntoBlocks(text, maxChars: 50);
      expect(blocks.length, greaterThan(1));
      for (final block in blocks) {
        expect(block.length, lessThanOrEqualTo(50));
        expect(block.endsWith('。'), isTrue);
      }
      expect(blocks.join(), text);
    });

    test('空文本返回空列表', () {
      expect(splitReaderTextIntoBlocks('   '), isEmpty);
    });
  });
}
