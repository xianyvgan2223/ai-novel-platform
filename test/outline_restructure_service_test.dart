import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/novel_writing/outline_editing/model/outline_restructure_models.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/service/outline_restructure_service.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_record.dart';

void main() {
  final service = OutlineRestructureService();

  test('解析「先大事件后小事件」的 DSL，标题与多行概要都保留', () {
    const raw = '''
@@MAJOR
T: 雨夜进城
S: 顾泽在城门口被拦下。
S: 他用一枚旧徽章换来通行。
@@MINOR
T: 门洞里的交易
S: 守卫认出徽章，态度突然变化。
@@MINOR
T: 第一具尸体
S: 城内传来尖叫。
@@END
''';
    final parsed = service.parseResult(raw, expectsMajor: true);
    expect(parsed.error, isEmpty);
    final result = parsed.result!;
    expect(result.events.length, 3);
    expect(result.majorCount, 1);
    expect(result.minorCount, 2);
    expect(result.events.first.isMajor, isTrue);
    expect(result.events.first.title, '雨夜进城');
    expect(result.events.first.summary, '顾泽在城门口被拦下。\n他用一枚旧徽章换来通行。');
    expect(result.events[1].summary, '守卫认出徽章，态度突然变化。');
  });

  test('只有小事件的范围：只接受小事件，并保留标题', () {
    const raw = '''
@@MINOR
T: 门洞里的交易
S: 守卫认出徽章。
@@END
''';
    final parsed = service.parseResult(raw, expectsMajor: false);
    expect(parsed.error, isEmpty);
    expect(parsed.result!.events.single.isMajor, isFalse);
    expect(parsed.result!.events.single.title, '门洞里的交易');
  });

  test('包含大事件的范围：小事件出现在大事件之前时报错', () {
    const raw = '''
@@MINOR
T: 先出现的小事件
S: 不该出现。
@@MAJOR
T: 大事件
S: 概要。
@@END
''';
    final parsed = service.parseResult(raw, expectsMajor: true);
    expect(parsed.result, isNull);
    expect(parsed.error, contains('小事件'));
  });

  test('只有小事件的范围：模型输出大事件时报错', () {
    const raw = '''
@@MAJOR
T: 大事件
S: 概要。
@@END
''';
    final parsed = service.parseResult(raw, expectsMajor: false);
    expect(parsed.result, isNull);
    expect(parsed.error, contains('本次只重构小事件'));
  });

  test('只选大事件的范围：模型补写小事件时报错', () {
    const raw = '''
@@MAJOR
T: 大事件
S: 概要。
@@MINOR
T: 补写的小事件
S: 不该出现。
@@END
''';
    final parsed = service.parseResult(
      raw,
      expectsMajor: true,
      allowMinor: false,
    );
    expect(parsed.result, isNull);
    expect(parsed.error, contains('只选了大事件'));
  });

  test('只有小事件的范围：提示词允许多个，不能只输出一个', () {
    final scope = OutlineRestructureScope(
      selectedLocalIds: const [1],
      startEventIndex: 2,
      endEventIndex: 2,
      selectedEvents: const [
        OutlineRestructureEvent(isMajor: false, title: '门洞', summary: '旧概要'),
      ],
      hasMajor: false,
      parentMajor: const OutlineRestructureEvent(
        isMajor: true,
        title: '雨夜进城',
        summary: '大事件概要',
      ),
      beforeMajors: const [],
      afterMajors: const [],
    );
    final prompt = service.buildSystemPrompt(
      outline: OutlineRecord(title: '测试小说'),
      scope: scope,
    );
    expect(prompt, contains('不要求与现有数量相同'));
    expect(prompt, contains('用户要几个就输出几个'));
    expect(prompt, isNot(contains('1-3 句')));
    expect(prompt, contains('不限制字数'));
  });

  test('大事件检查点 / 小事件阶段有各自的提示词和输出格式', () {
    final scope = OutlineRestructureScope(
      selectedLocalIds: const [1, 2],
      startEventIndex: 1,
      endEventIndex: 2,
      selectedEvents: const [
        OutlineRestructureEvent(isMajor: true, title: '大事件甲', summary: '概要甲'),
        OutlineRestructureEvent(isMajor: false, title: '小事件乙', summary: '概要乙'),
      ],
      hasMajor: true,
      parentMajor: null,
      beforeMajors: const [],
      afterMajors: const [],
    );
    final majors = service.buildSystemPrompt(
      outline: OutlineRecord(title: '测试小说'),
      scope: scope,
      phase: 'majors',
    );
    expect(majors, contains('本次是大事件检查点'));
    expect(majors, contains('@@MAJOR'));
    expect(majors, isNot(contains('@@MINOR')));

    final minors = service.buildSystemPrompt(
      outline: OutlineRecord(title: '测试小说'),
      scope: scope,
      phase: 'minors',
    );
    expect(minors, contains('大事件已经由用户确认'));
    expect(minors, contains('@@MAJOR'));
    expect(minors, contains('@@MINOR'));
  });

  test('动态上下文顺序：范围前后大事件在范围内现有事件之前', () {
    final scope = OutlineRestructureScope(
      selectedLocalIds: const [1],
      startEventIndex: 3,
      endEventIndex: 3,
      selectedEvents: const [
        OutlineRestructureEvent(
          isMajor: false,
          title: '当前小事件',
          summary: '当前概要',
        ),
      ],
      hasMajor: false,
      parentMajor: const OutlineRestructureEvent(
        isMajor: true,
        title: '所属大事件',
        summary: '所属概要',
      ),
      beforeMajors: const [
        OutlineRestructureEvent(isMajor: true, title: '前一个大事件', summary: '前概要'),
      ],
      afterMajors: const [
        OutlineRestructureEvent(isMajor: true, title: '后一个大事件', summary: '后概要'),
      ],
    );
    final prompt = service.buildSystemPrompt(
      outline: OutlineRecord(title: '测试小说'),
      scope: scope,
    );
    final before = prompt.indexOf('【范围之前的大事件】');
    final after = prompt.indexOf('【范围之后的大事件】');
    final current = prompt.indexOf('【范围内现有事件】');
    expect(before, greaterThan(0));
    expect(after, greaterThan(before));
    expect(current, greaterThan(after));
  });

  test('解析 @@PLAN 方案，并和支持数量约束的提示词一起工作', () {
    const raw = '''
@@PLAN
P: 1. 这一段的冲突起得太晚。
P: 2. 把两次追杀合并成一次。
@@MAJOR
T: 大事件甲
S: 概要甲。
@@END
''';
    final parsed = service.parseResult(raw, expectsMajor: true);
    expect(parsed.error, isEmpty);
    expect(parsed.result!.plan, contains('冲突起得太晚'));
    expect(parsed.result!.plan, contains('两次追杀合并'));

    final scope = OutlineRestructureScope(
      selectedLocalIds: const [1, 2],
      startEventIndex: 3,
      endEventIndex: 4,
      selectedEvents: const [
        OutlineRestructureEvent(isMajor: true, title: '甲', summary: '甲概要'),
        OutlineRestructureEvent(isMajor: false, title: '乙', summary: '乙概要'),
      ],
      hasMajor: true,
      parentMajor: null,
      beforeMajors: const [
        OutlineRestructureEvent(isMajor: true, title: '更早', summary: '更早概要'),
        OutlineRestructureEvent(isMajor: true, title: '最近', summary: '最近概要'),
      ],
      afterMajors: const [
        OutlineRestructureEvent(isMajor: true, title: '下一', summary: '下一概要'),
        OutlineRestructureEvent(isMajor: true, title: '更后', summary: '更后概要'),
      ],
    );
    final prompt = service.buildSystemPrompt(
      outline: OutlineRecord(title: '测试小说'),
      scope: scope,
      requestedMajorCount: 5,
      beforeMajorCount: 1,
      afterMajorCount: 1,
    );
    expect(prompt, contains('数量偏好'));
    expect(prompt, contains('5 个大事件'));
    expect(prompt, contains('数量不是硬性要求'));
    expect(prompt, contains('最近'));
    expect(prompt, isNot(contains('更早')));
    expect(prompt, contains('下一'));
    expect(prompt, isNot(contains('更后')));
  });

  test('缺少概要不载入，避免生成空事件', () {
    const raw = '''
@@MAJOR
T: 只有标题
@@END
''';
    final parsed = service.parseResult(raw, expectsMajor: true);
    expect(parsed.result, isNull);
    expect(parsed.error, contains('缺少概要'));
  });

  test('模型忽略 DSL 直接写规范大纲时，兜底仍能解析', () {
    const raw = '''
══ 大事件3：雨夜进城 ══
顾泽在城门口被拦下。

○ 小事件1：门洞里的交易
守卫认出徽章。
''';
    final parsed = service.parseResult(raw, expectsMajor: true);
    expect(parsed.error, isEmpty);
    expect(parsed.result!.events.length, 2);
    expect(parsed.result!.events.first.title, '雨夜进城');
  });

  test('提示词把稳定上下文放在 system 前部，并明确生成顺序', () {
    final scope = OutlineRestructureScope(
      selectedLocalIds: const [1],
      startEventIndex: 2,
      endEventIndex: 3,
      selectedEvents: const [
        OutlineRestructureEvent(isMajor: false, title: '门洞', summary: '旧概要'),
      ],
      hasMajor: false,
      parentMajor: const OutlineRestructureEvent(
        isMajor: true,
        title: '雨夜进城',
        summary: '大事件概要',
      ),
      beforeMajors: const [],
      afterMajors: const [],
    );
    final prompt = service.buildSystemPrompt(
      outline: OutlineRecord(title: '测试小说', genre: '都市'),
      scope: scope,
    );
    expect(prompt, contains('【硬性边界】'));
    expect(prompt, contains('【生成顺序】'));
    expect(prompt, contains('不得输出大事件'));
    expect(prompt.indexOf('【硬性边界】'), lessThan(prompt.indexOf('【重构范围】')));
  });

  test('大事件是完整事件，小事件由概要拆分并覆盖概要', () {
    const scope = OutlineRestructureScope(
      selectedLocalIds: [1, 2],
      startEventIndex: 3,
      endEventIndex: 4,
      selectedEvents: [
        OutlineRestructureEvent(isMajor: true, title: '甲', summary: '甲概要'),
        OutlineRestructureEvent(isMajor: false, title: '乙', summary: '乙概要'),
      ],
      hasMajor: true,
      parentMajor: null,
      beforeMajors: [],
      afterMajors: [],
    );
    final outline = OutlineRecord(title: '测试小说', genre: '都市');

    final all = service.buildSystemPrompt(outline: outline, scope: scope);
    expect(all, contains('【大事件 / 小事件的定义】'));
    expect(all, contains('完整的事件'));
    expect(all, contains('大事件的概要必须'));
    expect(all, contains('拆分'));
    expect(all, contains('完整覆盖'));
    expect(all, contains('概要统领、细节拆分'));
    expect(
      all,
      contains('同属一个大事件的小事件按顺序读下来，应当等价于该大事件的概要'),
    );

    final minors = service.buildSystemPrompt(
      outline: outline,
      scope: scope,
      phase: 'minors',
    );
    expect(minors, contains('把每个大事件概要拆成若干小事件'));
    expect(minors, contains('不能新增概要之外的重大剧情'));

    final majors = service.buildSystemPrompt(
      outline: outline,
      scope: scope,
      phase: 'majors',
    );
    expect(majors, contains('可以拆成几个小事件'));
    expect(majors, isNot(contains('@@MINOR')));
  });
}
