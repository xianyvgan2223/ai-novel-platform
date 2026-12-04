// lib/features/database/data/database_snapshot_client.dart
//
// 手机端的「上传 / 查看 / 拉取数据库」HTTP 客户端。
//
// 连接地址与令牌完全复用原同步设置：自动尝试 USB 隧道、历史地址、
// 热点、局域网广播和网段扫描。

import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../sync/application/sync_service.dart';
import '../../sync/data/server_discovery.dart';
import '../domain/database_snapshot.dart';

class DatabaseSnapshotException implements Exception {
  final String message;

  const DatabaseSnapshotException(this.message);

  @override
  String toString() => message;
}

class DatabaseSnapshotClient {
  final String baseUrl;
  final String channelLabel;
  final String token;
  final String deviceId;
  final Dio _dio;

  DatabaseSnapshotClient({
    required this.baseUrl,
    required this.channelLabel,
    required this.token,
    required this.deviceId,
  }) : _dio = Dio(
         BaseOptions(
           baseUrl: baseUrl,
           connectTimeout: const Duration(seconds: 8),
           receiveTimeout: const Duration(minutes: 10),
           sendTimeout: const Duration(minutes: 10),
           headers: <String, dynamic>{
             if (token.isNotEmpty) 'x-api-token': token,
             if (deviceId.isNotEmpty) 'x-device-id': deviceId,
           },
         ),
       );

  /// 找到电脑并建立客户端。
  static Future<DatabaseSnapshotClient> connect({
    bool force = false,
    void Function(String message)? onProgress,
  }) async {
    final resolved = await SyncService.resolveAddress(
      force: force,
      onProgress: (message, {current, total}) => onProgress?.call(message),
    );
    if (resolved == null) {
      throw const DatabaseSnapshotException(
        '没有找到电脑上的服务。\n'
        '请确认电脑后端已启动，手机与电脑在同一 Wi-Fi（或电脑连着手机热点）；'
        'USB 连接时后端会自动建隧道，可直接重试。',
      );
    }
    return DatabaseSnapshotClient(
      baseUrl: resolved.baseUrl,
      channelLabel: resolved.kind.label,
      token: await SyncService.getToken(),
      deviceId: await SyncService.ensureDeviceId(),
    );
  }

  Future<List<DatabaseSnapshot>> list() async {
    try {
      final res = await _dio.get<dynamic>('/api/db/list');
      final data = _unwrap(res);
      final raw = data['snapshots'];
      if (raw is! List) return const <DatabaseSnapshot>[];
      return <DatabaseSnapshot>[
        for (final item in raw)
          if (item is Map)
            DatabaseSnapshot.fromJson(Map<String, dynamic>.from(item)),
      ].where((item) => item.id.isNotEmpty).toList();
    } catch (e) {
      _fail(e);
    }
  }

  Future<DatabaseSnapshot> upload({
    required String db,
    required String fileName,
    required Uint8List bytes,
    required String deviceName,
    required String appVersion,
    void Function(int sent, int total)? onProgress,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        '/api/db/upload',
        queryParameters: <String, dynamic>{
          'db': db,
          'fileName': fileName,
          'deviceName': deviceName,
          'appVersion': appVersion,
        },
        data: bytes,
        onSendProgress: onProgress,
        options: Options(contentType: 'application/octet-stream'),
      );
      return DatabaseSnapshot.fromJson(_unwrap(res));
    } catch (e) {
      _fail(e);
    }
  }

  Future<Uint8List> download(
    String id, {
    void Function(int received, int total)? onProgress,
  }) async {
    try {
      final res = await _dio.get<List<int>>(
        '/api/db/${Uri.encodeComponent(id)}/download',
        onReceiveProgress: onProgress,
        options: Options(responseType: ResponseType.bytes),
      );
      final data = res.data;
      if (data == null) return Uint8List(0);
      return data is Uint8List ? data : Uint8List.fromList(data);
    } catch (e) {
      _fail(e);
    }
  }

  Map<String, dynamic> _unwrap(Response<dynamic> res) {
    final body = res.data;
    if (body is! Map) {
      throw const DatabaseSnapshotException('电脑返回了非预期内容，请确认地址指向本项目后端');
    }
    if (body['ok'] != true) {
      throw DatabaseSnapshotException((body['error'] ?? '电脑返回失败').toString());
    }
    final data = body['data'];
    if (data is Map) return Map<String, dynamic>.from(data);
    return <String, dynamic>{};
  }

  Never _fail(Object error) {
    if (error is DatabaseSnapshotException) throw error;
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.connectionError:
          throw DatabaseSnapshotException(
            '连不上电脑上的服务：$baseUrl\n'
            '请确认电脑后端已启动、手机与电脑在同一 Wi-Fi；'
            'USB 连接时后端会自动建隧道，可直接重试。',
          );
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
          throw const DatabaseSnapshotException('传输超时，数据库可能较大，请靠近路由器后重试');
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode;
          final body = error.response?.data;
          final detail = body is Map && body['error'] != null
              ? '：${body['error']}'
              : '';
          if (code == 401) {
            throw const DatabaseSnapshotException('接口令牌不正确，请先在电脑端检查 API 令牌');
          }
          throw DatabaseSnapshotException('电脑返回错误 ${code ?? ''}$detail');
        default:
          throw DatabaseSnapshotException('网络异常：${error.message ?? error}');
      }
    }
    throw DatabaseSnapshotException('数据库操作失败：$error');
  }
}
