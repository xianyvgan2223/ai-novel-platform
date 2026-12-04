// lib/features/reader/presentation/reader_source_style.dart
//
// 书架列表 / 阅读页共用：来源图标、来源配色、时间文案。

import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../domain/reader_book.dart';

IconData readerSourceIcon(ReaderBookSource source) {
  switch (source) {
    case ReaderBookSource.local:
      return Icons.smartphone_rounded;
    case ReaderBookSource.remote:
      return Icons.cloud_download_rounded;
    case ReaderBookSource.merged:
      return Icons.call_merge_rounded;
  }
}

Color readerSourceColor(BuildContext context, ReaderBookSource source) {
  final p = context.palette;
  switch (source) {
    case ReaderBookSource.local:
      return p.textPrimary;
    case ReaderBookSource.remote:
      return p.accent;
    case ReaderBookSource.merged:
      return p.textSecondary;
  }
}

Color readerSourceSoftColor(BuildContext context, ReaderBookSource source) {
  final p = context.palette;
  switch (source) {
    case ReaderBookSource.local:
      return p.surfaceMuted;
    case ReaderBookSource.remote:
      return p.accentSoft;
    case ReaderBookSource.merged:
      return p.surfaceMuted;
  }
}

/// 列表里的时间：今年只显示 `MM-dd HH:mm`，跨年显示 `yyyy-MM-dd`。
String readerFormatDate(DateTime time) {
  if (time.millisecondsSinceEpoch <= 0) return '';
  final now = DateTime.now();
  String pad(int value) => value.toString().padLeft(2, '0');
  if (time.year == now.year) {
    return '${pad(time.month)}-${pad(time.day)} '
        '${pad(time.hour)}:${pad(time.minute)}';
  }
  return '${time.year}-${pad(time.month)}-${pad(time.day)}';
}
