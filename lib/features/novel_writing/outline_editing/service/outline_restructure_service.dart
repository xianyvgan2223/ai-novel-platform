import 'package:dio/dio.dart';

import '../../chapter_writing/service/chapter_write_service.dart';
import '../../shared/domain/chapter_setting.dart';
import '../../shared/domain/outline_record.dart';
import '../../shared/outline_event_parser.dart';
import '../../shared/outline_event_syntax.dart';
import '../model/outline_restructure_models.dart';

/// 「事件重构」的提示词、请求与结果解析。
///
/// 一段对话里选区、前后大事件和小说设定都不变，所以它们全部放在 system
/// prompt 的前部；多轮对话只在末尾追加用户的新要求。这样同一轮对话的请求
/// 前缀稳定，能命中 DeepSeek 的上下文缓存，也避免每轮把相同内容重复放到
/// 历史末尾。
class OutlineRestructureService {
  static const int maxHistory = 12;
  static const int maxEvents = 80;
  static const int _maxContextSummaryChars = 600;

  final ChapterWriteService _chapterService;

  OutlineRestructureService({ChapterWriteService? chapterService})
    : _chapterService = chapterService ?? ChapterWriteService();

  Future<({String apiKey, ChapterSetting chapterSetting})> loadSettings() =>
      _chapterService.loadSettings();

  Future<void> streamChat({
    required String apiKey,
    required Map<String, dynamic> apiParams,
    required List<Map<String, dynamic>> messages,
    CancelToken? cancelToken,
    required void Function(Map<String, dynamic> chunk) onChunk,
    required void Function() onDone,
    required void Function(String error) onError,
  }) => _chapterService.streamWrite(
    apiKey: apiKey,
    apiParams: apiParams,
    messages: messages,
    cancelToken: cancelToken,
    onChunk: onChunk,
    onDone: onDone,
    onError: onError,
  );

  Future<String> chatOnce({
    required String apiKey,
    required Map<String, dynamic> apiParams,
    required List<Map<String, dynamic>> messages,
  }) => _chapterService.chatOnce(
    apiKey: apiKey,
    apiParams: apiParams,
    messages: messages,
  );

  /// 组装请求：稳定 system（规则 + 设定 + 选区上下文）+ 历史 + 本轮要求。
  List<Map<String, dynamic>> buildMessages({
    required OutlineRecord outline,
    required OutlineRestructureScope scope,
    required List<OutlineRestructureMessage> history,
    required String userInput,
    String phase = 'all',
    String summary = '',
    int? beforeMajorCount,
    int? afterMajorCount,
    int? requestedMajorCount,
    int? requestedMinorCount,
  }) {
    final recent = history.length > maxHistory
        ? history.sublist(history.length - maxHistory)
        : history;
    return <Map<String, dynamic>>[
      {
        'role': 'system',
        'content': buildSystemPrompt(
          outline: outline,
          scope: scope,
          phase: phase,
          summary: summary,
          beforeMajorCount: beforeMajorCount,
          afterMajorCount: afterMajorCount,
          requestedMajorCount: requestedMajorCount,
          requestedMinorCount: requestedMinorCount,
        ),
      },
      for (final m in recent)
        if (!m.streaming && !m.error && _historyText(m).trim().isNotEmpty)
          {'role': m.isUser ? 'user' : 'assistant', 'content': _historyText(m)},
      {'role': 'user', 'content': userInput.trim()},
    ];
  }

  String _historyText(OutlineRestructureMessage message) {
    if (!message.isUser && message.hasResult) {
      return message.result!.toDsl();
    }
    return message.apiContent.trim().isNotEmpty
        ? message.apiContent
        : message.content;
  }

  String buildSystemPrompt({
    required OutlineRecord outline,
    required OutlineRestructureScope scope,
    String phase = 'all',
    String summary = '',
    int? beforeMajorCount,
    int? afterMajorCount,
    int? requestedMajorCount,
    int? requestedMinorCount,
  }) {
    final beforeMajors = _takeBefore(scope.beforeMajors, beforeMajorCount);
    final afterMajors = _takeAfter(scope.afterMajors, afterMajorCount);
    final buf = StringBuffer()
      ..writeln(
        '你是小说大纲「事件重构」助手。你的任务不是润色单条事件，而是把用户选中的一段大纲重新设计成前后连贯、因果成立、节奏合理的一组事件。',
      )
      ..writeln()
      ..writeln('【硬性边界】')
      ..writeln('- 只重构【重构范围】内的事件；范围之前、之后的大事件只读，不得改写、删除或在输出里复述。')
      ..writeln('- 输出必须是一个完整的新版本，不是修改说明、不是 diff、不是建议。')
      ..writeln('- 不输出寒暄、解释、Markdown 代码块或标题编号；标题里不要写「大事件N / 小事件N」。')
      ..writeln('- 与前后大事件保持时间、人物、伏笔、地点和因果一致；不要凭空引入未出现的重要设定。')
      ..writeln()
      ..writeln('【大事件 / 小事件的定义】（与「一键生成大纲」一致，严格遵守）')
      ..writeln('- 大事件必须是一个**完整的事件**：有起因、推进、转折和结果，跨越时间与场景，能独立成章；禁止把单个场景、单次对话、单个动作步骤当作大事件。')
      ..writeln('- 大事件的概要必须**统领**它名下的全部小事件：写清起因、关键转折、必须出现的人物 / 伏笔和最终结果，读完概要就能知道这一段完整发生了什么；小事件只是这份概要的展开。')
      ..writeln('- 小事件是从大事件概要里**拆分**出来的情节单元，不是执行步骤：每个小事件要有自己的场景、冲突和变化（好：场景+冲突+变化；差：下一个动作步骤）。')
      ..writeln('- 一个大事件名下的所有小事件按顺序读下来，必须**完整覆盖**该大事件概要里的关键情节、转折、场面、人物与伏笔；不能只写开头几段就收尾，也不能超出概要范围另起炉灶。')
      ..writeln('- 小事件之间要有递进关系，禁止平铺流水账。')
      ..writeln()
      ..writeln('【生成顺序】');
    if (phase == 'majors') {
      buf
        ..writeln('- 本次是大事件检查点：只生成大事件，不输出任何小事件。')
        ..writeln('- 先完整设计范围内的大事件标题与概述；事件数量按重构需要决定，不要求与原来相同。')
        ..writeln('- 大事件概要要写到「可以拆成几个小事件」的程度：把这一段的关键节拍（谁做了什么、发生了什么转折、结果如何）写清楚，后续拆小事件时只做展开，不再新增重大剧情。')
        ..writeln('- 小事件会在用户确认大事件后单独生成。');
    } else if (phase == 'minors') {
      buf
        ..writeln('- 大事件已经由用户确认，必须逐字保留用户给出的大事件标题与概要，不得改写、增删或调整顺序。')
        ..writeln('- 本次只在此基础上补写每个大事件名下的小事件；小事件数量按用户要求决定。')
        ..writeln('- 把每个大事件概要拆成若干小事件：小事件组合起来必须覆盖概要里的全部关键情节、转折、场面、人物与伏笔，不能遗漏，也不能新增概要之外的重大剧情。')
        ..writeln('- 不要把同一个动作拆成多个小事件；每个小事件都要有场景、冲突和变化。')
        ..writeln('- 输出仍按「大事件 -> 它名下的小事件」的完整顺序，方便程序校验。');
    } else if (scope.hasMajor) {
      buf
        ..writeln('- 先想清楚范围内所有大事件的标题与概述，再写每个大事件名下的小事件。')
        ..writeln('- 每个大事件都必须是完整事件，概要要统领它名下的全部小事件；先把这份概要写全，再把它拆成小事件逐个展开。')
        ..writeln('- 小事件只能展开概要，不能引入概要没写的重要剧情或人物；同属一个大事件的小事件按顺序读下来，应当等价于该大事件的概要。')
        ..writeln('- 输出顺序必须是：大事件 -> 它名下的小事件 -> 下一个大事件；小事件绝不能出现在任何大事件之前。')
        ..writeln('- 必须至少输出一个大事件；每个大事件都要有标题和概要，小事件归属前一个大事件。')
        ..writeln('- 大事件 / 小事件的数量都可以按重构需要调整，不要求与现有数量相同；用户明确要求数量时尽量接近，但数量不是硬性要求，不够也没关系。');
      if (!scope.hasMinor) {
        buf.writeln('- 本次范围**只选了大事件**，不要补写任何小事件；原有小事件会原样保留。');
        buf.writeln('- 概要要能独立成章，并能概括该大事件名下原有小事件的内容，不要与它们矛盾。');
      }
    } else {
      buf
        ..writeln('- 本次范围只有小事件，不得输出大事件，也不得改写【所属大事件】。')
        ..writeln('- 这些小事件必须全部归到【所属大事件】名下；按时间顺序输出，保持该大事件的既有走向。')
        ..writeln('- 这些小事件是从【所属大事件】的概要里拆出来的：组合起来要覆盖概要的关键情节、转折与结果，不得新增概要之外的重大剧情。')
        ..writeln('- **小事件数量按用户要求决定，不要求与现有数量相同**；用户要几个就输出几个，不能只输出一个。');
    }
    if (requestedMajorCount != null && requestedMajorCount > 0) {
      buf.writeln(
        '- **数量偏好**：用户本轮希望大约 $requestedMajorCount 个大事件，尽量按这个数量组织；'
        '如果剧情上合并更合理、只能给出更少的大事件，以结构连贯为先，不要为了凑数硬拆。',
      );
    }
    if (requestedMinorCount != null && requestedMinorCount > 0) {
      buf.writeln(
        '- **数量偏好**：用户本轮希望大约 $requestedMinorCount 个小事件，尽量接近这个数量；'
        '不要为了凑数写空事件，也不要因为数量要求把事件硬塞在一起。',
      );
    }
    buf
      ..writeln()
      ..writeln('【输出格式】逐行严格按下面的 DSL，不要加任何其它符号：')
      ..writeln('@@PLAN')
      ..writeln('P: 1. 这一段现在的问题 / 要改什么')
      ..writeln('P: 2. 重构后的节拍或结构变化')
      ..writeln('P: 3. 与前后大事件的衔接方式')
      ..writeln('（方案 3-6 条即可，先输出方案，再输出事件）');
    if (phase == 'majors' ||
        phase == 'minors' ||
        (phase != 'minors' && scope.hasMajor)) {
      buf
        ..writeln('@@MAJOR')
        ..writeln('T: 大事件标题')
        ..writeln('S: 大事件概要第一行')
        ..writeln('S: 大事件概要第二行（没有第二行就省略）');
    }
    if (phase == 'minors' || (phase != 'majors' && scope.hasMinor)) {
      buf
        ..writeln('@@MINOR')
        ..writeln('T: 小事件标题')
        ..writeln('S: 小事件概要第一行');
    }
    buf
      ..writeln('@@END')
      ..writeln('- 每个事件至少一行 T: 和一行 S:；概要可以多行，每行都以 S: 开头。')
      ..writeln('- 大事件与它名下的小事件是「概要统领、细节拆分」的关系：小事件合起来要覆盖大事件概要，不能各写各的。')
      ..writeln('- 输出前自检：把一个事件名下的小事件按顺序连起来读，是否覆盖了它概要里的每个关键情节与结果；有缺口就补小事件，不要留空洞。')
      ..writeln('- **不限制字数或篇幅**：按剧情需要把标题与概要写完整，不要为了凑长度或省长度而压缩；也不要在提示词里输出字数统计。')
      ..writeln('- 只输出【重构范围】对应的事件，不要输出范围外事件。')
      ..writeln();
    if (summary.trim().isNotEmpty) {
      buf
        ..writeln('【更早对话的检查点】')
        ..writeln('下面是更早轮次的压缩摘要，把它当作已确认的上下文，不要向用户复述：')
        ..writeln(summary.trim())
        ..writeln();
    }
    buf
      ..writeln('【小说设定】')
      ..writeln('书名：${_orNone(outline.title)}')
      ..writeln('类型：${_orNone(outline.genre)}')
      ..writeln('主题：${_orNone(outline.theme)}')
      ..writeln('主角：${_orNone(outline.protagonist)}')
      ..writeln('世界观：${_orNone(outline.worldview)}')
      ..writeln()
      ..writeln(
        '【重构范围】${scope.rangeLabel}，共 ${scope.selectedCount} 个事件（大事件 ${scope.selectedEvents.where((e) => e.isMajor).length} / 小事件 ${scope.selectedEvents.where((e) => !e.isMajor).length}）',
      );

    if (scope.parentMajor != null) {
      buf
        ..writeln()
        ..writeln('【所属大事件】（只读，不得改写）')
        ..writeln(_formatEvent(scope.parentMajor!));
    }

    buf
      ..writeln()
      ..writeln('【范围之前的大事件】（按时间先后，只读，用于承接）');
    if (beforeMajors.isEmpty) {
      buf.writeln('（无）');
    } else {
      for (final e in beforeMajors) {
        buf.writeln(_formatEvent(e));
      }
    }

    buf
      ..writeln()
      ..writeln('【范围之后的大事件】（按时间先后，只读，用于收束和衔接）');
    if (afterMajors.isEmpty) {
      buf.writeln('（无）');
    } else {
      for (final e in afterMajors) {
        buf.writeln(_formatEvent(e));
      }
    }

    buf
      ..writeln()
      ..writeln('【范围内现有事件】（供理解要改什么，可在重构后替换）');
    for (var i = 0; i < scope.selectedEvents.length; i++) {
      buf.writeln('${i + 1}. ${_formatEvent(scope.selectedEvents[i])}');
    }
    return buf.toString();
  }

  String _formatEvent(OutlineRestructureEvent e) {
    final summary = e.summary.trim();
    final clipped = summary.length > _maxContextSummaryChars
        ? '${summary.substring(0, _maxContextSummaryChars)}……'
        : summary;
    return '${e.typeLabel}《${e.title.trim()}》：${clipped.isEmpty ? "（无概要）" : clipped}';
  }

  String _orNone(String value) => value.trim().isEmpty ? '（未填写）' : value.trim();

  /// 前文注入取**离选区最近**的 N 个；未指定时取全部。
  List<OutlineRestructureEvent> _takeBefore(
    List<OutlineRestructureEvent> all,
    int? count,
  ) {
    if (count == null) return all;
    if (count <= 0) return const [];
    if (count >= all.length) return all;
    return all.sublist(all.length - count);
  }

  /// 后文注入取离选区最近的 N 个；未指定时取全部。
  List<OutlineRestructureEvent> _takeAfter(
    List<OutlineRestructureEvent> all,
    int? count,
  ) {
    if (count == null) return all;
    if (count <= 0) return const [];
    if (count >= all.length) return all;
    return all.sublist(0, count);
  }

  /// 把模型输出解析成结构化事件。返回结果或可展示的错误原因。
  ({OutlineRestructureResult? result, String error}) parseResult(
    String raw, {
    required bool expectsMajor,
    bool allowMinor = true,
  }) {
    final cleaned = _stripCodeFence(raw).trim();
    if (cleaned.isEmpty) return (result: null, error: '模型没有返回内容');

    var parsed = _parseDsl(cleaned);
    if (parsed.result == null) {
      // 模型偶尔会沿用大纲正文的规范标题。兜底按共享解析器再读一次；
      // 仍要求类型 / 顺序满足本次范围，宁可报错也不把格式错的文本载入大纲。
      final chapters = parseOutlineEvents(cleaned, outlineId: 0);
      final looksLikeOutline =
          chapters.length > 1 ||
          (chapters.length == 1 && chapters.first.eventTitle != '正文');
      if (looksLikeOutline) {
        parsed = (
          result: OutlineRestructureResult([
            for (final c in chapters) OutlineRestructureEvent.fromChapter(c),
          ]),
          error: '',
        );
      }
    }

    final result = parsed.result;
    if (result == null) return parsed;
    final validation = _validate(
      result,
      expectsMajor: expectsMajor,
      allowMinor: allowMinor,
    );
    if (validation.isNotEmpty) return (result: null, error: validation);
    return (result: result, error: '');
  }

  ({OutlineRestructureResult? result, String error}) _parseDsl(String text) {
    final events = <OutlineRestructureEvent>[];
    final planLines = <String>[];
    var inPlan = false;
    var inBlock = false;
    var isMajor = false;
    var title = '';
    final summaryLines = <String>[];

    void flush() {
      if (!inBlock) return;
      final t = stripNestedEventPrefix(title.trim()).trim();
      final s = summaryLines
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .join('\n')
          .trim();
      if (t.isNotEmpty) {
        events.add(
          OutlineRestructureEvent(isMajor: isMajor, title: t, summary: s),
        );
      }
      inBlock = false;
      title = '';
      summaryLines.clear();
    }

    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('```')) continue;
      if (line == '@@END') {
        flush();
        break;
      }
      if (line == '@@PLAN') {
        flush();
        inPlan = true;
        continue;
      }
      if (line == '@@MAJOR' || line == '@@MINOR') {
        flush();
        inPlan = false;
        inBlock = true;
        isMajor = line == '@@MAJOR';
        continue;
      }
      if (inPlan) {
        if (line.startsWith('P:') ||
            line.startsWith('P：') ||
            line.startsWith('方案:') ||
            line.startsWith('方案：')) {
          planLines.add(
            line.substring(line.indexOf(RegExp(r'[:：]')) + 1).trim(),
          );
        } else {
          planLines.add(line);
        }
        continue;
      }
      if (!inBlock) continue;
      if (line.startsWith('T:') ||
          line.startsWith('T：') ||
          line.startsWith('标题:') ||
          line.startsWith('标题：')) {
        title = line.substring(line.indexOf(RegExp(r'[:：]')) + 1).trim();
        continue;
      }
      if (line.startsWith('S:') ||
          line.startsWith('S：') ||
          line.startsWith('概要:') ||
          line.startsWith('概要：')) {
        summaryLines.add(
          line.substring(line.indexOf(RegExp(r'[:：]')) + 1).trim(),
        );
        continue;
      }
      // 容错：模型没写 S: 时，把块内其它行当作概要追加
      summaryLines.add(line);
    }
    flush();

    if (events.isEmpty) {
      return (result: null, error: '模型输出里没有可识别的事件');
    }
    final plan = planLines
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .join('\n')
        .trim();
    return (result: OutlineRestructureResult(events, plan: plan), error: '');
  }

  String _validate(
    OutlineRestructureResult result, {
    required bool expectsMajor,
    required bool allowMinor,
  }) {
    if (result.events.length > maxEvents) {
      return '生成的事件过多（${result.events.length} 个），请缩小范围或分几次重构';
    }
    if (!allowMinor && result.hasMinor) {
      return '本次范围只选了大事件，模型却补写了小事件';
    }
    var seenMajor = false;
    for (var i = 0; i < result.events.length; i++) {
      final e = result.events[i];
      if (e.title.trim().isEmpty) return '第 ${i + 1} 个事件缺少标题';
      if (e.summary.trim().isEmpty) return '第 ${i + 1} 个事件「${e.title}」缺少概要';
      if (e.isMajor) {
        seenMajor = true;
        if (!expectsMajor) {
          return '本次只重构小事件，模型却输出了大事件「${e.title}」';
        }
      } else {
        if (expectsMajor && !seenMajor) {
          return '小事件「${e.title}」出现在任何大事件之前，无法载入大纲';
        }
      }
    }
    if (expectsMajor && !seenMajor) {
      return '本次范围包含大事件，但模型没有输出任何大事件';
    }
    if (!expectsMajor && result.hasMajor) {
      return '本次范围只有小事件，模型输出里不应出现大事件';
    }
    return '';
  }

  String _stripCodeFence(String raw) {
    final lines = raw.replaceAll('\r\n', '\n').split('\n');
    final kept = <String>[];
    var inFence = false;
    for (final line in lines) {
      if (line.trim().startsWith('```')) {
        inFence = !inFence;
        continue;
      }
      if (!inFence) kept.add(line);
    }
    return kept.join('\n');
  }
}
