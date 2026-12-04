// lib/features/reader/domain/reader_book.dart
//
// 阅读器书架里的一本 txt。
//
// 正文不进这里：书目索引只存轻量元信息，正文单独落在
// `<应用文档目录>/reader/books/<id>.txt`，避免书架列表一次读入几十万字。

/// 一本书的来源，决定书架上的图标与标签。
enum ReaderBookSource {
  /// 从手机里选文件导入
  local('local', '本地'),

  /// 从电脑（网页端 B站转文字）通过局域网下载
  remote('remote', '来自电脑'),

  /// 在 App 里把多本 txt 合并生成
  merged('merged', '合并');

  final String raw;
  final String label;

  const ReaderBookSource(this.raw, this.label);

  static ReaderBookSource fromRaw(String? value) {
    for (final source in ReaderBookSource.values) {
      if (source.raw == value) return source;
    }
    return ReaderBookSource.local;
  }
}

class ReaderBook {
  final String id;
  final String title;
  final int chars;
  final ReaderBookSource source;

  /// 远程下载时对应的网页端文稿 id；本地导入为空
  final String remoteId;

  /// 远程文稿类型：transcript（原文稿）/ summary（AI 总结）
  final String remoteKind;

  final DateTime createdAt;
  final DateTime updatedAt;

  const ReaderBook({
    required this.id,
    required this.title,
    required this.chars,
    required this.source,
    this.remoteId = '',
    this.remoteKind = '',
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isRemote => source == ReaderBookSource.remote;

  /// 列表副标题里的来源说明（远程再带上原文稿 / AI 总结）。
  String get sourceLabel {
    if (source == ReaderBookSource.remote) {
      final kind = remoteKind == 'summary' ? 'AI 总结' : '原文稿';
      return '${source.label} · $kind';
    }
    return source.label;
  }

  ReaderBook copyWith({String? title, int? chars, DateTime? updatedAt}) {
    return ReaderBook(
      id: id,
      title: title ?? this.title,
      chars: chars ?? this.chars,
      source: source,
      remoteId: remoteId,
      remoteKind: remoteKind,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'title': title,
    'chars': chars,
    'source': source.raw,
    'remoteId': remoteId,
    'remoteKind': remoteKind,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  static ReaderBook fromJson(Map<String, dynamic> json) {
    final created = _dateOf(json['createdAt']);
    return ReaderBook(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      chars: (json['chars'] as num?)?.toInt() ?? 0,
      source: ReaderBookSource.fromRaw(json['source']?.toString()),
      remoteId: (json['remoteId'] ?? '').toString(),
      remoteKind: (json['remoteKind'] ?? '').toString(),
      createdAt: created,
      updatedAt: _dateOf(json['updatedAt'], fallback: created),
    );
  }

  static DateTime _dateOf(Object? value, {DateTime? fallback}) {
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    return parsed ?? fallback ?? DateTime.fromMillisecondsSinceEpoch(0);
  }
}
