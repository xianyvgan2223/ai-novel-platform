import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_edit_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_restructure_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/model/outline_restructure_models.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_chapter.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_record.dart';
import 'package:deepseekapp/features/novel_writing/shared/outline_event_parser.dart';

/// 「事件重构」应用结果：正文格式、卡片结构、一步撤销 / 重做。
void main() {
  OutlineChapter ch(
    int id,
    int index,
    String type,
    String title,
    String summary, {
    String content = '',
  }) => OutlineChapter(
    id: id,
    outlineId: 7,
    eventIndex: index,
    eventType: type,
    eventTitle: title,
    eventSummary: summary,
    content: content,
  );

  List<OutlineChapter> chapters() => [
    ch(1, 1, 'major', '雨夜进城', '顾泽进城。'),
    ch(2, 2, 'minor', '门洞交易', '守卫认出徽章。', content: '已写正文'),
    ch(3, 3, 'minor', '第一具尸体', '城内传来尖叫。'),
    ch(4, 4, 'major', '天亮之前', '顾泽必须离开。'),
    ch(5, 5, 'minor', '城门关闭', '他赶在最后一刻出城。'),
  ];

  final content = [
    '══ 大事件1：雨夜进城 ══',
    '顾泽进城。',
    '',
    '○ 小事件1：门洞交易',
    '守卫认出徽章。',
    '',
    '○ 小事件2：第一具尸体',
    '城内传来尖叫。',
    '',
    '══ 大事件2：天亮之前 ══',
    '顾泽必须离开。',
    '',
    '○ 小事件1：城门关闭',
    '他赶在最后一刻出城。',
  ].join('\n');

  OutlineEditController build() {
    final c = OutlineEditController(
      OutlineRecord(title: 'T', content: content),
    );
    c.init(chapters());
    c.allChapters = chapters();
    return c;
  }

  OutlineRestructureResult result({bool sameShape = false}) =>
      OutlineRestructureResult([
        OutlineRestructureEvent(
          isMajor: true,
          title: '雨夜进城（重构）',
          summary: '顾泽被拦在城门外。\n他用旧徽章换到一次进城机会。',
        ),
        OutlineRestructureEvent(
          isMajor: false,
          title: '门洞交易（重构）',
          summary: '守卫认出徽章，放他进城。',
        ),
        // 默认版删掉原第二个小事件，改变结构；sameShape 版保留它，
        // 用来验证「数量与大小事件类型都不变」时复用原行和正文。
        if (sameShape)
          const OutlineRestructureEvent(
            isMajor: false,
            title: '第一具尸体（重构）',
            summary: '城内传来尖叫。',
          ),
        const OutlineRestructureEvent(
          isMajor: true,
          title: '天亮之前（重构）',
          summary: '顾泽必须在黎明前离开。',
        ),
        const OutlineRestructureEvent(
          isMajor: false,
          title: '城门关闭（重构）',
          summary: '他赶在最后一刻出城。',
        ),
      ]);

  test('选区包含大事件：可调整结构，正文只重排编号、范围外不动', () {
    final c = build();
    addTearDown(c.dispose);
    final built = OutlineRestructureController.buildScope(c);
    expect(built.error, isEmpty);
    final scope = built.scope!;
    expect(scope.hasMajor, isTrue);
    expect(scope.startEventIndex, 1);
    expect(scope.endEventIndex, 5);

    final error = c.applyRestructure(scope: scope, result: result());
    expect(error, isEmpty);
    expect(c.drafts.length, 4);
    expect(c.drafts.map((d) => d.title).toList(), [
      '雨夜进城（重构）',
      '门洞交易（重构）',
      '天亮之前（重构）',
      '城门关闭（重构）',
    ]);
    final parsed = parseOutlineEvents(c.outlineContent, outlineId: 7);
    expect(parsed.map((e) => e.eventTitle).toList(), [
      '雨夜进城（重构）',
      '门洞交易（重构）',
      '天亮之前（重构）',
      '城门关闭（重构）',
    ]);
    // 第二个大事件之前的小事件从 1 编号；编号由代码重排，不写死。
    expect(c.outlineContent, contains('○ 小事件1：门洞交易（重构）'));
    expect(c.outlineContent, contains('══ 大事件2：天亮之前（重构） ══'));
    expect(c.outlineContent, contains('○ 小事件1：城门关闭（重构）'));
  });

  test('数量与类型不变：保留原有行 id / 正文，只更新标题概要', () {
    final c = build();
    addTearDown(c.dispose);
    final scope = OutlineRestructureController.buildScope(c).scope!;
    final originalBody = c.drafts[1].chapter.content;

    final error = c.applyRestructure(
      scope: scope,
      result: result(sameShape: true),
    );
    expect(error, isEmpty);
    expect(c.drafts.length, 5);
    expect(c.drafts[1].chapterId, 2);
    expect(c.drafts[1].chapter.content, originalBody);
    expect(c.drafts[1].forceDirty, isTrue);
    expect(c.drafts[1].title, '门洞交易（重构）');
    expect(c.outlineContent, contains('○ 小事件1：门洞交易（重构）'));
  });

  test('应用结果可一步撤销、再反撤销', () {
    final c = build();
    addTearDown(c.dispose);
    final scope = OutlineRestructureController.buildScope(c).scope!;
    final beforeText = c.outlineContent;
    final beforeTitles = c.drafts.map((d) => d.title).toList();

    expect(c.applyRestructure(scope: scope, result: result()), isEmpty);
    expect(c.canUndo, isTrue);
    c.undo();
    expect(c.drafts.map((d) => d.title).toList(), beforeTitles);
    expect(c.outlineContent, beforeText);

    expect(c.canRedo, isTrue);
    c.redo();
    expect(c.drafts.first.title, '雨夜进城（重构）');
    expect(c.outlineContent, contains('══ 大事件1：雨夜进城（重构） ══'));
  });

  test('只有小事件：以其所属大事件为基准，不输出大事件', () {
    final c = build();
    addTearDown(c.dispose);
    // 只编辑小事件：门洞交易 / 第一具尸体
    final onlyMinors = OutlineEditController(
      OutlineRecord(title: 'T', content: content),
    );
    onlyMinors.init(chapters().sublist(1, 3));
    addTearDown(onlyMinors.dispose);

    final built = OutlineRestructureController.buildScope(onlyMinors);
    expect(built.error, isEmpty);
    final scope = built.scope!;
    expect(scope.hasMajor, isFalse);
    expect(scope.parentMajor?.title, '雨夜进城');
    expect(scope.startEventIndex, 2);
    expect(scope.endEventIndex, 3);

    final error = onlyMinors.applyRestructure(
      scope: scope,
      result: const OutlineRestructureResult([
        OutlineRestructureEvent(
          isMajor: false,
          title: '门洞里的交易',
          summary: '守卫认出了旧徽章。',
        ),
        OutlineRestructureEvent(
          isMajor: false,
          title: '第一声钟响',
          summary: '钟楼传来第一声钟响。',
        ),
      ]),
    );
    expect(error, isEmpty);
    expect(onlyMinors.drafts.length, 2);
    expect(onlyMinors.drafts.first.title, '门洞里的交易');
    expect(onlyMinors.outlineContent, contains('══ 大事件1：雨夜进城 ══'));
    // 在所属大事件内部从 1 重新编号
    expect(onlyMinors.outlineContent, contains('○ 小事件1：门洞里的交易'));
    expect(onlyMinors.outlineContent, contains('○ 小事件2：第一声钟响'));
    // 范围外的大事件仍然在
    expect(onlyMinors.outlineContent, contains('══ 大事件2：天亮之前 ══'));
  });

  test('只选一个大事件：只改大事件，原有小事件原样保留', () {
    final c = OutlineEditController(
      OutlineRecord(title: 'T', content: content),
    );
    c.init([chapters()[0]]);
    c.allChapters = chapters();
    addTearDown(c.dispose);

    final built = OutlineRestructureController.buildScope(c);
    expect(built.error, isEmpty);
    final scope = built.scope!;
    expect(scope.hasMajor, isTrue);
    expect(scope.hasMinor, isFalse);

    final error = c.applyRestructure(
      scope: scope,
      result: const OutlineRestructureResult([
        OutlineRestructureEvent(
          isMajor: true,
          title: '雨夜进城（只改大事件）',
          summary: '顾泽被拦在城门外。',
        ),
      ]),
    );
    expect(error, isEmpty);
    expect(c.drafts.single.title, '雨夜进城（只改大事件）');
    // 原有小事件没有被删，也没有被补写成新的一套
    expect(c.outlineContent, contains('○ 小事件1：门洞交易'));
    expect(c.outlineContent, contains('○ 小事件2：第一具尸体'));
    expect(c.outlineContent, contains('══ 大事件1：雨夜进城（只改大事件） ══'));
  });

  test('只选一个小事件时，可以按用户要求重构出多个小事件', () {
    final c = OutlineEditController(
      OutlineRecord(title: 'T', content: content),
    );
    c.init([chapters()[1]]); // 只编辑「门洞交易」
    addTearDown(c.dispose);

    final scope = OutlineRestructureController.buildScope(c).scope!;
    expect(scope.hasMinor, isTrue);
    final error = c.applyRestructure(
      scope: scope,
      result: const OutlineRestructureResult([
        OutlineRestructureEvent(
          isMajor: false,
          title: '门洞交易（一）',
          summary: '守卫先看徽章。',
        ),
        OutlineRestructureEvent(
          isMajor: false,
          title: '门洞交易（二）',
          summary: '守卫去叫管事。',
        ),
        OutlineRestructureEvent(
          isMajor: false,
          title: '门洞交易（三）',
          summary: '管事放行。',
        ),
      ]),
    );
    expect(error, isEmpty);
    expect(c.drafts.length, 3);
    expect(c.outlineContent, contains('○ 小事件1：门洞交易（一）'));
    expect(c.outlineContent, contains('○ 小事件2：门洞交易（二）'));
    expect(c.outlineContent, contains('○ 小事件3：门洞交易（三）'));
    // 原有兄弟小事件仍在，编号顺延
    expect(c.outlineContent, contains('○ 小事件4：第一具尸体'));
  });

  test('保存后撤销再保存：结构不变的重构也会重新标记为未保存', () {
    final c = build();
    addTearDown(c.dispose);
    final scope = OutlineRestructureController.buildScope(c).scope!;
    expect(
      c.applyRestructure(scope: scope, result: result(sameShape: true)),
      isEmpty,
    );
    c.debugMarkPersistedForTest();

    c.undo();
    expect(c.drafts.first.title, '雨夜进城');
    expect(c.hasUnsaved, isTrue, reason: '撤回重构后必须还能保存回 DB');
    expect(c.dirtyCount, greaterThan(0));
  });

  test('保存后撤销结构变化：也保留未保存状态，避免保存直接返回 0', () {
    final c = build();
    addTearDown(c.dispose);
    final scope = OutlineRestructureController.buildScope(c).scope!;
    expect(c.applyRestructure(scope: scope, result: result()), isEmpty);
    c.debugMarkPersistedForTest();

    c.undo();
    expect(c.drafts.length, 5);
    expect(c.hasUnsaved, isTrue);
    expect(c.hasStructureChanges, isTrue);
  });

  test('选区分散时不允许重构', () {
    final c = OutlineEditController(
      OutlineRecord(title: 'T', content: content),
    );
    c.init([chapters()[0], chapters()[2]]);
    c.allChapters = chapters();
    addTearDown(c.dispose);

    final built = OutlineRestructureController.buildScope(c);
    expect(built.scope, isNull);
    expect(built.error, contains('连续'));
  });
}
