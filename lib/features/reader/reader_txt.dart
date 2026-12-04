// lib/features/reader/reader_txt.dart
//
// 阅读器的纯文本逻辑：标题清洗、正文规范化、合并格式。
// 不碰文件系统 / 网络，方便单测。

/// 合并时两篇之间的分隔线（与网页端「合并下载」保持一致）。
const String kReaderMergeSeparator =
    '\n\n----------------------------------------\n\n';

/// 导入 / 下载前统一正文：去 BOM、CRLF → LF、去首尾空白。
String normalizeReaderText(String text) {
  var value = text;
  if (value.startsWith('\uFEFF')) value = value.substring(1);
  value = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  return value.trim();
}

/// 按字符（Unicode 码点）统计字数，中文一字算一字。
int readerCharCount(String text) => text.runes.length;

/// 文件名 → 书名：去掉 `.txt` 后缀与首尾空白，空文件名用「未命名文稿」。
String readerTitleFromFileName(String fileName) {
  var stem = fileName.replaceAll('\\', '/').trim();
  final slash = stem.lastIndexOf('/');
  if (slash >= 0) stem = stem.substring(slash + 1);
  if (stem.toLowerCase().endsWith('.txt')) {
    stem = stem.substring(0, stem.length - 4);
  }
  stem = stem.trim();
  return stem.isEmpty ? '未命名文稿' : stem;
}

/// 合并后的默认书名：`合并-20261204-1830`。
String defaultReaderMergeTitle(DateTime now) {
  String pad(int value) => value.toString().padLeft(2, '0');
  return '合并-${now.year}${pad(now.month)}${pad(now.day)}'
      '-${pad(now.hour)}${pad(now.minute)}';
}

/// 合并正文：每篇前加 `【标题】`，中间用分隔线连接。
///
/// 空内容跳过；全部为空时返回空串，由调用方提示。
String buildMergedReaderText(List<({String title, String content})> parts) {
  final blocks = <String>[];
  for (final part in parts) {
    final content = part.content.trim();
    if (content.isEmpty) continue;
    final title = part.title.trim().isEmpty ? '未命名文稿' : part.title.trim();
    blocks.add('【$title】\n$content');
  }
  return blocks.join(kReaderMergeSeparator);
}
