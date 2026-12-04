// lib/features/reader/reader_pagination.dart
//
// 翻页阅读的分页计算。
//
// 用 TextPainter 的 maxLines 限制只排版「一页」的行数，再按最后一行的
// 位置找切分点；单页排版量与页面大小同阶，不会因为全文几十万字而卡死。
// 分页在页面尺寸 / 字号变化时重新计算，计算放在首帧之后，先给用户一个
// 加载指示，避免切模式时整页卡住。

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 把 [text] 切成适合当前可视区域的分页文本（不修改原文，只按页切分）。
List<String> paginateReaderText({
  required String text,
  required TextStyle style,
  required double maxWidth,
  required double maxHeight,
}) {
  final content = text.trim();
  if (content.isEmpty || maxWidth <= 1 || maxHeight <= 1) {
    return const <String>[];
  }

  final direction = TextDirection.ltr;

  // 行高：用两行样本测量，避免 fontSize * height 与实际字体行高有偏差。
  final probe = TextPainter(
    text: TextSpan(text: '中\n中', style: style),
    textDirection: direction,
  )..layout(maxWidth: maxWidth);
  final lineHeight = math.max(1.0, probe.height / 2);
  final linesPerPage = math.max(1, (maxHeight / lineHeight).floor());

  // 估算每页字符数，用来限制单次 layout 的候选长度。
  final sample = content.length > 80 ? content.substring(0, 80) : content;
  final sampleText = sample.replaceAll(RegExp(r'\s+'), '');
  final samplePainter = TextPainter(
    text: TextSpan(text: sampleText.isEmpty ? '中' : sampleText, style: style),
    textDirection: direction,
  )..layout();
  final charWidth = sampleText.isEmpty
      ? 1.0
      : math.max(1.0, samplePainter.width / sampleText.runes.length);
  final charsPerLine = math.max(1, (maxWidth / charWidth).floor());
  final estimated = math.max(1, charsPerLine * linesPerPage);

  final pages = <String>[];
  var rest = content;

  while (rest.isNotEmpty) {
    var take = math.min(rest.length, math.max(estimated * 2, 800));
    TextPainter? painter;

    // 候选没填满一页时逐步扩大，最多扩两次，避免反复 layout。
    for (var attempt = 0; attempt < 3; attempt++) {
      final candidate = rest.substring(0, take);
      painter = TextPainter(
        text: TextSpan(text: candidate, style: style),
        textDirection: direction,
        maxLines: linesPerPage,
      )..layout(maxWidth: maxWidth);
      if (painter.didExceedMaxLines || take >= rest.length) break;
      final next = math.min(rest.length, take * 2);
      if (next == take) break;
      take = next;
    }

    final measured = painter!;
    int cut;
    if (measured.didExceedMaxLines) {
      final position = measured.getPositionForOffset(
        Offset(maxWidth - 0.5, math.max(1, measured.height - 0.5)),
      );
      cut = position.offset;
    } else {
      cut = take;
    }

    if (cut <= 0) {
      cut = math.min(rest.length, math.max(1, estimated));
    }
    cut = cut.clamp(1, rest.length);
    cut = _adjustPageBreak(rest, cut);

    final page = rest.substring(0, cut).trimRight();
    if (page.isNotEmpty) {
      pages.add(page);
    } else if (cut >= rest.length) {
      break;
    }
    rest = rest.substring(cut).trimLeft();
  }

  return pages;
}

/// 尽量把切分点挪到句末 / 换行处，避免一句话被硬切在两页。
int _adjustPageBreak(String text, int cut) {
  if (cut <= 1 || cut >= text.length) return cut;
  final start = math.max(0, cut - 40);
  final window = text.substring(start, cut);
  var best = -1;
  for (final marker in const <String>[
    '\n',
    '。',
    '！',
    '？',
    '；',
    '…',
    '.',
    '!',
    '?',
    ';',
  ]) {
    final index = window.lastIndexOf(marker);
    if (index > best) best = index;
  }
  if (best >= window.length ~/ 3) {
    return start + best + 1;
  }
  return cut;
}
