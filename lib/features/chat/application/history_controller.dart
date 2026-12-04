/// lib/controllers/history_controller.dart
/// 历史会话控制器 — 管理会话列表的分页加载、新建、删除
/// 基于 ChangeNotifier + Riverpod 暴露全局状态
library;

import 'package:flutter/foundation.dart';
import '../domain/chat_session.dart';
import '../data/chat_session_service.dart';

/// 会话分页加载器（单测可注入假实现）。
typedef HistorySessionPageLoader =
    Future<List<ChatSession>> Function({
      required int offset,
      required int limit,
    });

class HistoryController extends ChangeNotifier {
  /// 每页展示多少条历史会话
  static const int pageSize = 15;

  final HistorySessionPageLoader _loadPage;

  HistoryController({HistorySessionPageLoader? loadPage})
    : _loadPage = loadPage ?? ChatSessionService.getSessionsPage;

  List<ChatSession> _sessions = [];
  bool _loaded = false;
  bool _loadingMore = false;
  bool _hasMore = true;

  /// 每次整页重载时递增；用于丢弃过期请求的结果。
  int _generation = 0;

  List<ChatSession> get sessions => _sessions;
  bool get isLoaded => _loaded;
  bool get isLoadingMore => _loadingMore;
  bool get hasMore => _hasMore;

  /// 重新加载第一页（打开抽屉、新建 / 删除后刷新用）。
  Future<void> loadSessions() async {
    final generation = ++_generation;
    _loadingMore = false;
    try {
      // 多取一条用来判断是否还有下一页，避免「刚好 15 条」时还要空点一次
      final rows = await _loadPage(offset: 0, limit: pageSize + 1);
      if (generation != _generation) return;
      _sessions = rows.take(pageSize).toList();
      _hasMore = rows.length > pageSize;
    } catch (_) {
      if (generation != _generation) return;
      _sessions = [];
      _hasMore = false;
    }
    _loaded = true;
    notifyListeners();
  }

  /// 加载下一页 15 条。
  Future<void> loadMore() async {
    if (!_loaded || _loadingMore || !_hasMore) return;
    final generation = _generation;
    _loadingMore = true;
    notifyListeners();
    try {
      final rows = await _loadPage(
        offset: _sessions.length,
        limit: pageSize + 1,
      );
      if (generation != _generation) return;
      // 分页期间如果有新会话插入，offset 可能让某条记录跨页重复；按 id 去重。
      final existingIds = <int?>{for (final session in _sessions) session.id};
      _sessions = <ChatSession>[
        ..._sessions,
        ...rows
            .take(pageSize)
            .where((session) => !existingIds.contains(session.id)),
      ];
      _hasMore = rows.length > pageSize;
    } catch (_) {
      if (generation != _generation) return;
      // 保持 hasMore，按钮可以重试
    } finally {
      if (generation == _generation) {
        _loadingMore = false;
        notifyListeners();
      }
    }
  }

  /// 新建空白会话并返回其 id
  Future<int?> createSession() async {
    final newSession = ChatSession(
      title: '新对话',
      createTime: DateTime.now().toIso8601String(),
    );
    final id = await ChatSessionService.insertSession(newSession);
    await loadSessions();
    return id;
  }

  /// 删除指定会话。
  ///
  /// 只移除本地列表里的这一条，不整页重载：用户可能已经翻了好几页，
  /// 删一条就回到第一页会很突兀。删空后再自动续一页。
  Future<void> deleteSession(int id) async {
    await ChatSessionService.deleteSession(id);
    _sessions = _sessions.where((session) => session.id != id).toList();
    notifyListeners();
    if (_sessions.isEmpty && _hasMore) {
      await loadMore();
    }
  }
}
