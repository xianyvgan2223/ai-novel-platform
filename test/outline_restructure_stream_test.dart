import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';

import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_edit_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_restructure_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/service/outline_restructure_service.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/view/page/outline_restructure_page.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/chapter_setting.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_chapter.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_record.dart';

/// 重构页的流式可见性：思考过程必须在生成过程中逐字出现，
/// 并且请求必须真正走 SSE（`stream: true`），而不是整段等非流式返回。
class _FakeService extends OutlineRestructureService {
  _FakeService(this.gate);

  final Completer<void> gate;
  bool sawStreamFlag = false;

  @override
  Future<({String apiKey, ChapterSetting chapterSetting})> loadSettings() async =>
      (apiKey: 'test-key', chapterSetting: const ChapterSetting());

  @override
  Future<String> chatOnce({
    required String apiKey,
    required Map<String, dynamic> apiParams,
    required List<Map<String, dynamic>> messages,
  }) async => '';

  @override
  Future<void> streamChat({
    required String apiKey,
    required Map<String, dynamic> apiParams,
    required List<Map<String, dynamic>> messages,
    CancelToken? cancelToken,
    required void Function(Map<String, dynamic> chunk) onChunk,
    required void Function() onDone,
    required void Function(String error) onError,
  }) async {
    sawStreamFlag = apiParams['stream'] == true;
    void emit(String key, String value) {
      onChunk({
        'choices': [
          {
            'delta': {key: value},
          },
        ],
      });
    }

    emit('reasoning_content', '先看范围里的大事件，再决定怎么合并。');
    emit('reasoning_content', '方案：把这一段的两个大事件重排成一个。');
    // 思考阶段停在这里，让测试能在「思考已流出、正文还没来」时检查界面。
    await gate.future;
    emit(
      'content',
      '@@PLAN\n'
      'P: 把这一段的两个大事件重排成一个\n'
      '@@MAJOR\n'
      'T: 雨夜进城（新）\n'
      'S: 顾泽在城门外遇到旧识。\n'
      '@@MINOR\n'
      'T: 门洞交易（新）\n'
      'S: 守卫认出徽章，放他进城。\n'
      '@@END\n',
    );
    onDone();
  }
}

void main() {
  OutlineChapter ch(
    int id,
    int index,
    String type,
    String title,
    String summary,
  ) => OutlineChapter(
    id: id,
    outlineId: 3,
    eventIndex: index,
    eventType: type,
    eventTitle: title,
    eventSummary: summary,
  );

  List<OutlineChapter> chapters() => [
    ch(1, 1, 'major', '开篇进城', '顾泽抵达城下。'),
    ch(2, 2, 'major', '雨夜进城', '顾泽进城。'),
    ch(3, 3, 'minor', '门洞交易', '守卫认出徽章。'),
    ch(4, 4, 'major', '天亮之前', '顾泽必须离开。'),
  ];

  String outlineContent() => [
    '══ 大事件1：开篇进城 ══',
    '顾泽抵达城下。',
    '',
    '══ 大事件2：雨夜进城 ══',
    '顾泽进城。',
    '',
    '○ 小事件1：门洞交易',
    '守卫认出徽章。',
    '',
    '══ 大事件3：天亮之前 ══',
    '顾泽必须离开。',
  ].join('\n');

  /// 选中事件 2-3：前后各有一个大事件可注入，注入数量输入框可用。
  OutlineEditController buildEdit() {
    final all = chapters();
    final c = OutlineEditController(
      OutlineRecord(title: 'T', content: outlineContent()),
    );
    c.init([all[1], all[2]]);
    c.allChapters = all;
    return c;
  }

  testWidgets('生成过程中就能看到思考过程，且请求走流式', (tester) async {
    final edit = buildEdit();
    addTearDown(edit.dispose);
    final built = OutlineRestructureController.buildScope(edit);
    expect(built.error, isEmpty);
    final scope = built.scope!;

    final gate = Completer<void>();
    final service = _FakeService(gate);
    final controller = OutlineRestructureController(
      edit: edit,
      scope: scope,
      service: service,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: OutlineRestructurePage(
          editController: edit,
          controller: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.maxInjectAfterMajors, 1);
    // 两个注入输入框 + 底部对话输入框
    expect(find.byType(TextField), findsNWidgets(3));

    unawaited(controller.send(controller.initialPrompt));
    await tester.pump();
    // 流式分片通知按 ~66ms 合并，等节流 Timer 触发后再断言
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 120));

    expect(service.sawStreamFlag, isTrue);
    expect(find.textContaining('正在思考重构方案'), findsOneWidget);
    expect(find.textContaining('思考过程 · '), findsOneWidget);
    expect(find.textContaining('先看范围里的大事件'), findsOneWidget);
    expect(find.textContaining('重排成一个'), findsOneWidget);
    // 生成中思考面板默认展开（面板头是收起箭头），此时还没有折叠的面板
    expect(find.byIcon(Icons.expand_more), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.textContaining('重构方案 · 已生成'), findsOneWidget);
    expect(find.textContaining('重构方案草稿'), findsNothing);
    expect(find.textContaining('思考过程（'), findsOneWidget);
    expect(find.text('选择这一版'), findsOneWidget);

    // 生成完成后思考和方案都默认收起，点一下才展开
    expect(find.byIcon(Icons.expand_more), findsNWidgets(2));
    expect(find.byIcon(Icons.expand_less), findsOneWidget); // 范围面板的收起箭头
    await tester.tap(find.textContaining('思考过程（'));
    await tester.pump();
    expect(find.byIcon(Icons.expand_less), findsNWidgets(2));
    expect(find.byIcon(Icons.expand_more), findsOneWidget);
  });

  testWidgets('注入大事件数量可以用键盘输入，并钳在上下限内', (tester) async {
    final edit = buildEdit();
    addTearDown(edit.dispose);
    final built = OutlineRestructureController.buildScope(edit);
    expect(built.error, isEmpty);
    final scope = built.scope!;

    final controller = OutlineRestructureController(
      edit: edit,
      scope: scope,
      service: _FakeService(Completer<void>()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: OutlineRestructurePage(
          editController: edit,
          controller: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.injectBeforeMajors, 1);
    expect(controller.injectAfterMajors, 1);

    final fields = find.byType(TextField);
    // 两个注入输入框 + 底部对话输入框
    expect(fields, findsNWidgets(3));

    // 前一个输入框：键盘输入 0 -> 立即生效
    await tester.enterText(fields.at(0), '0');
    await tester.pump();
    expect(controller.injectBeforeMajors, 0);

    // 超出上限：提交时钳回上限 1
    await tester.enterText(fields.at(0), '9');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(controller.injectBeforeMajors, 1);

    // 后一个输入框：输入 0 同样立即生效
    await tester.enterText(fields.at(1), '0');
    await tester.pump();
    expect(controller.injectAfterMajors, 0);
  });
}