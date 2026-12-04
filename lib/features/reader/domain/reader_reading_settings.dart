// lib/features/reader/domain/reader_reading_settings.dart
//
// 阅读页与「阅读设置」页共用的阅读方式 / 字号范围。

enum ReaderViewMode { scroll, paged }

const double kReaderMinFontSize = 13;
const double kReaderMaxFontSize = 28;
const double kReaderFontStep = 1;
