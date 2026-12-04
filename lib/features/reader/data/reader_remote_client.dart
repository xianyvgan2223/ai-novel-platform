// lib/features/reader/data/reader_remote_client.dart
//
// 通过局域网读取电脑（网页端）保存的 B站转文字文稿。
//
// 服务地址与访问令牌完全复用「设置 → 整库同步」里那一套：
// 先走上次的地址 / USB 隧道 / 局域网广播，找到后端后再调用
// `/api/bili/transcripts` 接口。

import 'package:dio/dio.dart';

import '../../sync/application/sync_service.dart';
import '../../sync/data/server_discovery.dart';

/// 连接 / 读取电脑文稿失败，message 可直接展示给用户。
class ReaderRemoteException implements Exception {
  final String message;

  const ReaderRemoteException(this.message);

  @override
  String toString() => message;
}

/// 网页端的一个文稿文件夹。
class ReaderRemoteFolder {
  final String id;
  final String name;
  final int createdAt;

  const ReaderRemoteFolder({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  static ReaderRemoteFolder fromJson(Map<String, dynamic> json) {
    return ReaderRemoteFolder(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 网页端保存的一条 B站文稿（轻量元信息，不含正文）。
class ReaderRemoteTranscript {
  final String id;
  final String title;
  final String kind;
  final String part;
  final String folderId;
  final int chars;
  final int createdAt;

  const ReaderRemoteTranscript({
    required this.id,
    required this.title,
    required this.kind,
    required this.part,
    required this.folderId,
    required this.chars,
    required this.createdAt,
  });

  bool get isSummary => kind == 'summary';

  String get kindLabel => isSummary ? 'AI 总结' : '原文稿';

  String get displayTitle {
    final value = title.trim();
    return value.isEmpty ? '未命名文稿' : value;
  }

  DateTime get createdTime =>
      DateTime.fromMillisecondsSinceEpoch(createdAt <= 0 ? 0 : createdAt);

  static ReaderRemoteTranscript fromJson(Map<String, dynamic> json) {
    return ReaderRemoteTranscript(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      kind: (json['kind'] ?? 'transcript').toString(),
      part: (json['part'] ?? '').toString(),
      folderId: (json['folderId'] ?? '').toString(),
      chars: (json['chars'] as num?)?.toInt() ?? 0,
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class ReaderRemoteClient {
  final String baseUrl;
  final String channelLabel;
  final String token;
  final Dio _dio;

  ReaderRemoteClient({
    required this.baseUrl,
    required this.channelLabel,
    required this.token,
  }) : _dio = Dio(
         BaseOptions(
           baseUrl: baseUrl,
           connectTimeout: const Duration(seconds: 6),
           receiveTimeout: const Duration(seconds: 30),
           sendTimeout: const Duration(seconds: 10),
           headers: token.isEmpty
               ? null
               : <String, String>{'x-api-token': token},
         ),
       );

  /// 找到电脑上的服务并建立客户端。
  ///
  /// [force] 为 true 时忽略缓存地址，重新走一遍 USB / 局域网解析链。
  static Future<ReaderRemoteClient> connect({
    bool force = false,
    void Function(String message)? onProgress,
  }) async {
    final resolved = await SyncService.resolveAddress(
      force: force,
      onProgress: (message, {current, total}) => onProgress?.call(message),
    );
    if (resolved == null) {
      throw const ReaderRemoteException(
        '没有找到电脑上的服务。\n'
        '请确认电脑后端已启动，手机与电脑在同一 Wi-Fi（或电脑连着手机热点）；'
        '也可以先在「设置 → 整库同步」里连接一次电脑。',
      );
    }
    return ReaderRemoteClient(
      baseUrl: resolved.baseUrl,
      channelLabel: resolved.kind.label,
      token: await SyncService.getToken(),
    );
  }

  /// 网页端保存的全部文稿（原文稿 + AI 总结，新→旧）。
  Future<List<ReaderRemoteTranscript>> listTranscripts() async {
    try {
      final res = await _dio.get<dynamic>('/api/bili/transcripts');
      final data = _unwrap(res);
      final raw = data['transcripts'];
      if (raw is! List) return const <ReaderRemoteTranscript>[];
      return <ReaderRemoteTranscript>[
        for (final item in raw)
          if (item is Map)
            ReaderRemoteTranscript.fromJson(Map<String, dynamic>.from(item)),
      ].where((item) => item.id.isNotEmpty).toList();
    } catch (e) {
      _fail(e);
    }
  }

  /// 网页端的文稿文件夹列表。
  Future<List<ReaderRemoteFolder>> listFolders() async {
    try {
      final res = await _dio.get<dynamic>('/api/bili/folders');
      final data = _unwrap(res);
      final raw = data['folders'];
      if (raw is! List) return const <ReaderRemoteFolder>[];
      return <ReaderRemoteFolder>[
        for (final item in raw)
          if (item is Map)
            ReaderRemoteFolder.fromJson(Map<String, dynamic>.from(item)),
      ].where((folder) => folder.id.isNotEmpty).toList();
    } catch (e) {
      _fail(e);
    }
  }

  /// 读取一条文稿的正文。
  Future<String> fetchText(String id) async {
    try {
      final res = await _dio.get<dynamic>(
        '/api/bili/transcripts/${Uri.encodeComponent(id)}',
      );
      final data = _unwrap(res);
      return (data['text'] ?? '').toString();
    } catch (e) {
      _fail(e);
    }
  }

  Map<String, dynamic> _unwrap(Response<dynamic> res) {
    final body = res.data;
    if (body is! Map) {
      throw const ReaderRemoteException('电脑返回了非预期内容，请确认地址指向本项目后端');
    }
    if (body['ok'] != true) {
      throw ReaderRemoteException((body['error'] ?? '电脑返回失败').toString());
    }
    final data = body['data'];
    if (data is Map) return Map<String, dynamic>.from(data);
    return <String, dynamic>{};
  }

  Never _fail(Object error) {
    if (error is ReaderRemoteException) throw error;
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.connectionError:
          throw ReaderRemoteException(
            '连不上电脑上的服务：$baseUrl\n'
            '请确认电脑后端已启动、手机与电脑在同一 Wi-Fi；'
            'USB 连接时后端会自动建隧道，可直接重试。',
          );
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
          throw const ReaderRemoteException('读取超时，电脑可能正忙，请稍后重试');
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode;
          final body = error.response?.data;
          final detail = body is Map && body['error'] != null
              ? '：${body['error']}'
              : '';
          if (code == 401) {
            throw const ReaderRemoteException('接口令牌不正确，请先在「设置 → 整库同步」里检查访问令牌');
          }
          throw ReaderRemoteException('电脑返回错误 ${code ?? ''}$detail');
        default:
          throw ReaderRemoteException('网络异常：${error.message ?? error}');
      }
    }
    throw ReaderRemoteException('读取电脑文稿失败：$error');
  }
}
