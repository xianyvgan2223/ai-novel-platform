/// 手机上传到电脑的整库 SQLite 快照。
class DatabaseSnapshot {
  final String id;
  final String db;
  final String deviceId;
  final String deviceName;
  final String appVersion;
  final String fileName;
  final int size;
  final int uploadedAt;

  const DatabaseSnapshot({
    required this.id,
    required this.db,
    required this.deviceId,
    required this.deviceName,
    required this.appVersion,
    required this.fileName,
    required this.size,
    required this.uploadedAt,
  });

  String get dbLabel => db == 'novel' ? 'novel.db' : 'deepseek.db';

  DateTime get uploadedTime =>
      DateTime.fromMillisecondsSinceEpoch(uploadedAt <= 0 ? 0 : uploadedAt);

  static DatabaseSnapshot fromJson(Map<String, dynamic> json) {
    return DatabaseSnapshot(
      id: (json['id'] ?? '').toString(),
      db: (json['db'] ?? 'deepseek').toString(),
      deviceId: (json['deviceId'] ?? '').toString(),
      deviceName: (json['deviceName'] ?? '').toString(),
      appVersion: (json['appVersion'] ?? '').toString(),
      fileName: (json['fileName'] ?? '').toString(),
      size: (json['size'] as num?)?.toInt() ?? 0,
      uploadedAt: (json['uploadedAt'] as num?)?.toInt() ?? 0,
    );
  }
}
