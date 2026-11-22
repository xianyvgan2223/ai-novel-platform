import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_edit_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/model/outline_edit_chat_message.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/view/widget/outline_ai_chat_sheet.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_chapter.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_record.dart';

/// AI 面板的流式渲染：
/// - 生成中：思考过程与正文都用普通 Text（避免逐片重建 EditableText）
/// - 生成结束：才换成 SelectableText，允许用户选中复制
void main() {
  OutlineChapter ch() => OutlineChapter(
    id: 1,
    outlineId: 1,
    eventIndex: 1,
    eventType: 'major',
    eventTitle: '甲',
    eventSummary: '甲的概要',
  );

  Future<void> pumpSheet(
    WidgetTester tester,
    OutlineEditController ctrl,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OutlineAiChatSheet(controller: ctrl)),
      ),
    );
    await tester.pump();
  }

  testWidgets('生成中 Text，结束后 SelectableText（正文与思考过程）', (tester) async {
    final ctrl = OutlineEditController(OutlineRecord(title: 'T'));
    ctrl.init([ch()]);
    final msg = OutlineEditChatMessage.assistant()
      ..content = '正在生成的大纲'
      ..thinking = '先分析人物动机'
      ..streaming = true;
    ctrl.messages.add(msg);

    await pumpSheet(tester, ctrl);

    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == '正在生成的大纲▍'),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((w) => w is SelectableText && w.data == '正在生成的大纲'),
      findsNothing,
    );

    // 展开思考过程：生成中同样是普通 Text
    await tester.tap(find.textContaining('思考过程'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == '先分析人物动机'),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((w) => w is SelectableText && w.data == '先分析人物动机'),
      findsNothing,
    );

    // 生成结束：正文与思考过程都换成 SelectableText
    msg.streaming = false;
    await pumpSheet(tester, ctrl);
    await tester.pump();

    expect(
      find.byWidgetPredicate((w) => w is SelectableText && w.data == '正在生成的大纲'),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == '正在生成的大纲▍'),
      findsNothing,
    );
    expect(
      find.byWidgetPredicate((w) => w is SelectableText && w.data == '先分析人物动机'),
      findsOneWidget,
    );
  });
}
