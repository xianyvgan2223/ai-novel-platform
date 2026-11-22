import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_edit_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_restructure_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/model/outline_restructure_models.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/view/page/outline_restructure_page.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_chapter.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_record.dart';

/// 重构页的候选选择：任意一轮结果都能点选，应用后回到编辑页。
void main() {
  OutlineChapter ch(
    int id,
    int index,
    String type,
    String title,
    String summary,
  ) => OutlineChapter(
    id: id,
    outlineId: 1,
    eventIndex: index,
    eventType: type,
    eventTitle: title,
    eventSummary: summary,
  );

  testWidgets('点「选择这一版」把结果写回编辑页并返回', (tester) async {
    final chapters = [
      ch(1, 1, 'major', '甲', '甲的概要'),
      ch(2, 2, 'minor', '乙', '乙的概要'),
    ];
    final edit = OutlineEditController(
      OutlineRecord(
        title: '测试小说',
        content: '══ 大事件1：甲 ══\n甲的概要\n\n○ 小事件1：乙\n乙的概要',
      ),
    );
    edit.init(chapters);
    edit.allChapters = chapters;
    addTearDown(edit.dispose);

    final scope = OutlineRestructureController.buildScope(edit).scope!;
    final restructure = OutlineRestructureController(edit: edit, scope: scope);
    addTearDown(restructure.dispose);
    final msg = OutlineRestructureMessage.assistant(1)
      ..result = const OutlineRestructureResult([
        OutlineRestructureEvent(isMajor: true, title: '甲（新）', summary: '甲的新概要'),
        OutlineRestructureEvent(
          isMajor: false,
          title: '乙（新）',
          summary: '乙的新概要',
        ),
      ])
      ..content = '已生成 1 个大事件、1 个小事件';
    restructure.messages.add(msg);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => OutlineRestructurePage(
                    editController: edit,
                    controller: restructure,
                  ),
                ),
              ),
              child: const Text('打开重构'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开重构'));
    await tester.pumpAndSettle();
    expect(find.text('选择这一版'), findsOneWidget);

    await tester.tap(find.text('选择这一版'));
    await tester.pumpAndSettle();

    expect(edit.drafts.first.title, '甲（新）');
    expect(edit.drafts.last.title, '乙（新）');
    expect(find.text('打开重构'), findsOneWidget);
  });
}
