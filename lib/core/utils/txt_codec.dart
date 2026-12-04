// lib/core/utils/txt_codec.dart
//
// 通用 txt 字节解码：自动识别 UTF-8 BOM / UTF-16LE / UTF-16BE。
//
// 阅读器导入本地 txt、写作模块导入大纲 txt 都走这一套，避免两处各写一份
// 解码逻辑后行为漂移。

import 'dart:convert';
import 'dart:typed_data';

/// UTF-8 BOM 字节。
const List<int> kTxtUtf8Bom = <int>[0xEF, 0xBB, 0xBF];

/// txt 解码失败（空文件 / 不认识的编码）。
class TxtDecodeException implements Exception {
  final String message;

  const TxtDecodeException(this.message);

  @override
  String toString() => message;
}

/// 解码 txt 字节（自动识别 UTF-8 BOM / UTF-16LE / UTF-16BE）。
///
/// 不认识编码时抛 [TxtDecodeException]，提示用户另存为 UTF-8；空文件同样抛异常。
String decodeTxtBytes(List<int> bytes) {
  if (bytes.isEmpty) {
    throw const TxtDecodeException('txt 文件是空的');
  }
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  if (_hasPrefix(data, kTxtUtf8Bom)) {
    return _decodeUtf8(data, 3);
  }
  if (_hasPrefix(data, const <int>[0xFF, 0xFE])) {
    return _decodeUtf16(data, 2, littleEndian: true);
  }
  if (_hasPrefix(data, const <int>[0xFE, 0xFF])) {
    return _decodeUtf16(data, 2, littleEndian: false);
  }
  return _decodeUtf8(data, 0);
}

bool _hasPrefix(Uint8List data, List<int> prefix) {
  if (data.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (data[i] != prefix[i]) return false;
  }
  return true;
}

String _decodeUtf8(Uint8List data, int offset) {
  try {
    return utf8.decode(data.sublist(offset));
  } on FormatException {
    throw const TxtDecodeException(
      '文件不是 UTF-8 / UTF-16 编码，请用记事本另存为 UTF-8 后再导入',
    );
  }
}

String _decodeUtf16(Uint8List data, int offset, {required bool littleEndian}) {
  final units = <int>[];
  for (var i = offset; i + 1 < data.length; i += 2) {
    units.add(
      littleEndian
          ? data[i] | (data[i + 1] << 8)
          : (data[i] << 8) | data[i + 1],
    );
  }
  return String.fromCharCodes(units);
}
