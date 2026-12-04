import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/chat/application/history_controller.dart';
import 'package:deepseekapp/features/chat/domain/chat_session.dart';

void main() {
  List<ChatSession> makeSessions(int count) {
    return List<ChatSession>.generate(
      count,
      (index) => ChatSession(
        id: index + 1,
        title: '会话 $index',
        createTime: DateTime(
          2026,
          1,
          1,
        ).add(Duration(minutes: index)).toIso8601String(),
      ),
    );
  }

  HistorySessionPageLoader pageLoader(
    List<ChatSession> all, {
    void Function(int offset, int limit)? onCall,
  }) {
    return ({required int offset, required int limit}) async {
      onCall?.call(offset, limit);
      return all.skip(offset).take(limit).toList();
    };
  }

  test('首次只加载 15 条，之后每次追加 15 条', () async {
    final all = makeSessions(34);
    final controller = HistoryController(loadPage: pageLoader(all));

    await controller.loadSessions();
    expect(controller.sessions, hasLength(15));
    expect(controller.hasMore, isTrue);

    await controller.loadMore();
    expect(controller.sessions, hasLength(30));
    expect(controller.hasMore, isTrue);

    await controller.loadMore();
    expect(controller.sessions, hasLength(34));
    expect(controller.hasMore, isFalse);

    // 到底后再点不会重复请求 / 追加
    await controller.loadMore();
    expect(controller.sessions, hasLength(34));
  });

  test('刚好一页时 hasMore 为 false（不用空点一次）', () async {
    final controller = HistoryController(
      loadPage: pageLoader(makeSessions(15)),
    );

    await controller.loadSessions();
    expect(controller.sessions, hasLength(15));
    expect(controller.hasMore, isFalse);
  });

  test('重新加载会回到第一页', () async {
    final controller = HistoryController(
      loadPage: pageLoader(makeSessions(40)),
    );

    await controller.loadSessions();
    await controller.loadMore();
    expect(controller.sessions, hasLength(30));

    await controller.loadSessions();
    expect(controller.sessions, hasLength(15));
    expect(controller.hasMore, isTrue);
  });

  test('加载中重复点击只请求一次', () async {
    var calls = 0;
    final controller = HistoryController(
      loadPage: pageLoader(makeSessions(50), onCall: (_, _) => calls++),
    );

    await controller.loadSessions();
    expect(calls, 1);

    final first = controller.loadMore();
    final second = controller.loadMore();
    await Future.wait([first, second]);

    expect(calls, 2);
    expect(controller.sessions, hasLength(30));
  });
}
