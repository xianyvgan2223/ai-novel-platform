import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_edit_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/view/page/outline_edit_page.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_chapter.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_record.dart';

/// 保存中的阻断提示：重排序号 / 写库期间用户不能点穿或返回。
void main() {
  OutlineChapter ch(int id, String type, String title) => OutlineChapter(
    id: id,
    outlineId: 1,
    eventIndex: id,
    eventType: type,
    eventTitle: title,
    eventSummary: '$title 的概要',
  );

  testWidgets('saving 时显示「正在保存，请勿退出」，返回也退不出去', (tester) async {
    final ctrl = OutlineEditController(
      OutlineRecord(title: '测试小说', content: '══ 大事件1：甲 ══\n\n○ 小事件1：乙'),
    );
    ctrl.init([ch(1, 'major', '甲'), ch(2, 'minor', '乙')]);
    // 直接摆出保存中的状态：saveAll 在本测试里没有可落库的记录（id 为 null），
    // 会瞬间结束，抓不到中间那一帧。
    ctrl.saving = true;

    await tester.pumpWidget(
      MaterialApp(
        home: OutlineEditPage(
          outline: OutlineRecord(title: '测试小说', content: ''),
          chapters: const [],
          controller: ctrl,
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('正在保存，请勿退出'), findsOneWidget);
    expect(find.text('正在重排事件序号并写入大纲'), findsOneWidget);

    // 遮罩挡住左上角返回，页面仍在
    await tester.tap(find.byIcon(Icons.arrow_back), warnIfMissed: false);
    await tester.pump();
    expect(find.byType(OutlineEditPage), findsOneWidget);
    expect(find.textContaining('正在保存，请勿退出'), findsOneWidget);
  });
}
