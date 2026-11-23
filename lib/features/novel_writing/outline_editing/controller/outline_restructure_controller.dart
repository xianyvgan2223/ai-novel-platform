import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../chat/application/ai_context_compactor.dart';
import '../../../chat/application/ai_usage_tracker.dart';
import '../../../chat/application/chat_context_budget.dart';
import '../../shared/domain/chapter_setting.dart';
import '../../shared/domain/outline_chapter.dart';
import '../../shared/outline_event_parser.dart';
import '../../shared/outline_text_sync.dart';
import '../controller/outline_edit_controller.dart';
import '../model/outline_edit_draft.dart';
import '../model/outline_restructure_models.dart';
import '../service/outline_restructure_service.dart';

/// 「事件重构」对话控制器：锁定一段选区，围绕它做多轮重构。
///
/// 对话对象由编辑页持有，所以用户选完一轮回到编辑页、再点「事件重构」时，
/// 消息仍在；编辑页保存成功后由编辑页调用 [dispose] 清掉。
class OutlineRestructureController extends ChangeNotifier {
  final OutlineEditController edit;
  final OutlineRestructureScope scope;
  final OutlineRestructureService service;

  final List<OutlineRestructureMessage> messages = [];
  bool chatting = false;
  String error = '';

  /// 上下文 / 缓存命中 / 压缩状态；重构页顶部的用量条直接读取。
  final AiUsageTracker usage = AiUsageTracker();
  String _summary = '';
  int _summaryCount = 0;

  int _nextMessageId = 1;
  CancelToken? _cancelToken;
  int _chatSeq = 0;
  bool _disposed = false;

  /// 当前对话是否开启大事件检查点 / 是否已经有检查点 / 是否已完成过检查点。
  bool _pauseAfterMajors = false;
  int? _checkpointMessageId;
  bool _checkpointDone = false;

  /// 注入上下文的大事件数量。上限由选区序号决定：
  /// 之前最多 [scope.beforeMajors].length 个，之后最多 [scope.afterMajors].length 个。
  int _injectBeforeMajors = 0;
  int _injectAfterMajors = 0;

  /// 最近一次请求是否开启了深度思考；关闭时界面会提示「看不到思考」的原因。
  bool _thinkingEnabled = false;

  OutlineRestructureController({
    required this.edit,
    required this.scope,
    OutlineRestructureService? service,
  }) : service = service ?? OutlineRestructureService() {
    _injectBeforeMajors = scope.beforeMajors.length;
    _injectAfterMajors = scope.afterMajors.length;
  }

  int get injectBeforeMajors => _injectBeforeMajors;
  int get injectAfterMajors => _injectAfterMajors;
  bool get thinkingEnabled => _thinkingEnabled;
  int get maxInjectBeforeMajors => scope.beforeMajors.length;
  int get maxInjectAfterMajors => scope.afterMajors.length;

  void setInjectBeforeMajors(int value) {
    final next = value.clamp(0, scope.beforeMajors.length);
    if (next == _injectBeforeMajors) return;
    _injectBeforeMajors = next;
    _safeNotify();
  }

  void setInjectAfterMajors(int value) {
    final next = value.clamp(0, scope.afterMajors.length);
    if (next == _injectAfterMajors) return;
    _injectAfterMajors = next;
    _safeNotify();
  }

  /// 进入页面时算好选区。返回 scope 或不能重构的原因。
  static ({OutlineRestructureScope? scope, String error}) buildScope(
    OutlineEditController edit,
  ) {
    if (edit.drafts.isEmpty) {
      return (scope: null, error: '没有可重构的事件');
    }
    final selected = List<OutlineEditDraft>.from(edit.drafts)
      ..sort((a, b) => a.eventIndex.compareTo(b.eventIndex));
    if (selected.any((d) => d.eventIndex < 1)) {
      return (scope: null, error: '事件序号还没准备好，请先保存一次');
    }
    final start = selected.first.eventIndex;
    final end = selected.last.eventIndex;
    for (var i = 0; i < selected.length; i++) {
      if (selected[i].eventIndex != start + i) {
        return (scope: null, error: '请选择连续的一段事件再重构');
      }
    }

    // 全篇结构优先用 DB 里的章节（带行 id / 正文）；上下文还没读回来时，
    // 至少从当前大纲正文解析出完整事件，才能判断“只有小事件”的所属大事件，
    // 也才能把范围外的大事件交给模型。只勾了几章时不能只看 drafts。
    final parsed = countOutlineEvents(edit.outlineContent) > 0
        ? parseOutlineEvents(
            edit.outlineContent,
            outlineId: edit.outline.id ?? 0,
          )
        : const <OutlineChapter>[];
    final base = edit.allChapters.isNotEmpty ? edit.allChapters : parsed;
    final selectedByIndex = <int, OutlineChapter>{
      for (final d in edit.drafts) d.eventIndex: d.chapter,
    };
    final all = <OutlineChapter>[
      for (final c in base) selectedByIndex[c.eventIndex] ?? c,
      for (final d in edit.drafts)
        if (!base.any((c) => c.eventIndex == d.eventIndex)) d.chapter,
    ]..sort((a, b) => a.eventIndex.compareTo(b.eventIndex));

    // 用全局章节校验选区是否完整；只勾了几条时不能把中间没勾的条目悄悄覆盖。
    final byIndex = <int, OutlineChapter>{for (final c in all) c.eventIndex: c};
    final selectedIndexes = <int>{for (final d in edit.drafts) d.eventIndex};
    for (var index = start; index <= end; index++) {
      if (!selectedIndexes.contains(index)) {
        return (scope: null, error: '请选择连续且完整的一段事件再重构');
      }
    }

    final hasMajor = selected.any((d) => d.isMajor);
    if (hasMajor && !selected.first.isMajor) {
      return (scope: null, error: '选区包含大事件时，必须从大事件开始选择');
    }
    if (hasMajor && selected.any((d) => !d.isMajor)) {
      // 选了大事件又选了部分小事件时，不能在小事件中间截断：否则新的大事件
      // 结构会与后面没选中的兄弟小事件混在一起。只选大事件（没有小事件）
      // 则允许，原小事件会原样保留。
      final next = byIndex[end + 1];
      if (next != null && !next.isMajor) {
        return (scope: null, error: '选区在某个大事件的小事件中间结束了，请选到该大事件名下最后一条');
      }
    }

    OutlineRestructureEvent? parentMajor;
    int? parentMajorIndex;
    if (!hasMajor) {
      for (var i = start - 1; i >= 1; i--) {
        final c = byIndex[i];
        if (c != null && c.isMajor) {
          parentMajor = OutlineRestructureEvent.fromChapter(c);
          parentMajorIndex = c.eventIndex;
          break;
        }
      }
      if (parentMajor == null) {
        return (scope: null, error: '所选小事件没有找到所属大事件');
      }
    }

    final selectedEvents = <OutlineRestructureEvent>[
      for (final d in selected)
        OutlineRestructureEvent(
          isMajor: d.isMajor,
          title: d.title,
          summary: d.summary,
        ),
    ];
    // 只有小事件时，所属大事件已经单独放在【所属大事件】；不要又在
    // 【范围之前的大事件】里重复一遍，白占上下文、也降低缓存前缀的稳定性。
    final beforeMajors = <OutlineRestructureEvent>[
      for (final c in all)
        if (c.eventIndex < start &&
            c.isMajor &&
            c.eventIndex != parentMajorIndex)
          OutlineRestructureEvent.fromChapter(c),
    ];
    final afterMajors = <OutlineRestructureEvent>[
      for (final c in all)
        if (c.eventIndex > end && c.isMajor)
          OutlineRestructureEvent.fromChapter(c),
    ];

    return (
      scope: OutlineRestructureScope(
        selectedLocalIds: [for (final d in selected) d.localId],
        startEventIndex: start,
        endEventIndex: end,
        selectedEvents: selectedEvents,
        hasMajor: hasMajor,
        parentMajor: parentMajor,
        beforeMajors: beforeMajors,
        afterMajors: afterMajors,
      ),
      error: '',
    );
  }

  String get initialPrompt => scope.hasMajor
      ? (scope.hasMinor
            ? '请重构所选范围：先输出完整的大事件，再为每个大事件输出它名下的小事件；保持与前后大事件的因果、人物和时间线衔接，不要改动范围外内容。'
            : '请只重构所选大事件（标题与概要），不要补写小事件，也不要改动范围外内容；原有小事件会保留。')
      : '请只重构所选小事件，以所属大事件为基准，不要输出或改写大事件；保持与前后剧情衔接。';

  Future<void> send(String input) async {
    final text = input.trim();
    if (text.isEmpty || chatting || usage.isCompacting) return;
    final settings = await service.loadSettings();
    if (_disposed) return;
    if (settings.apiKey.isEmpty) {
      error = '请先在设置中填写 API Key';
      _safeNotify();
      return;
    }
    _pauseAfterMajors = settings.chapterSetting.restructurePauseAfterMajors;
    final counts = _requestedCounts(text);

    // 已停在大事件检查点时，用户继续发要求 = 调整并重新生成大事件；
    // 先把旧检查点的编辑器收掉，避免同时出现两个可编辑检查点。
    if (_checkpointMessageId != null) {
      final old = _messageById(_checkpointMessageId!);
      old?.awaitingMajors = false;
      _checkpointMessageId = null;
      await _sendPhase(
        text,
        settings,
        phase: 'majors',
        checkpoint: true,
        requestedMajorCount: counts.major,
      );
      return;
    }

    // 每次新对话的第一次重构先走检查点；检查点完成后，后续追问直接
    // 生成完整版本，不再反复暂停。
    if (scope.hasMajor &&
        scope.hasMinor &&
        _pauseAfterMajors &&
        !_checkpointDone) {
      await _sendPhase(
        text,
        settings,
        phase: 'majors',
        checkpoint: true,
        requestedMajorCount: counts.major,
      );
      return;
    }

    await _sendPhase(
      text,
      settings,
      phase: 'all',
      checkpoint: false,
      requestedMajorCount: counts.major,
      requestedMinorCount: counts.minor,
    );
  }

  /// 用户在检查点改完大事件后，继续生成小事件。
  Future<void> continueWithMajors(
    int messageId,
    List<OutlineRestructureEvent> majors,
  ) async {
    if (chatting || usage.isCompacting) return;
    final normalized = <OutlineRestructureEvent>[
      for (final e in majors)
        OutlineRestructureEvent(
          isMajor: true,
          title: e.title.trim(),
          summary: e.summary.trim(),
        ),
    ];
    if (normalized.isEmpty ||
        normalized.any((e) => e.title.isEmpty || e.summary.isEmpty)) {
      error = '大事件检查点里还有空标题或空概要';
      _safeNotify();
      return;
    }
    final checkpoint = _messageById(messageId);
    if (checkpoint == null || !checkpoint.awaitingMajors) return;
    final settings = await service.loadSettings();
    if (_disposed) return;
    if (settings.apiKey.isEmpty) {
      error = '请先在设置中填写 API Key';
      _safeNotify();
      return;
    }

    checkpoint.awaitingMajors = false;
    checkpoint.result = OutlineRestructureResult(normalized);
    checkpoint.apiContent = checkpoint.result!.toDsl();
    checkpoint.content = '大事件已确认，正在生成小事件';
    _checkpointMessageId = null;
    _safeNotify();

    final confirmed = OutlineRestructureResult(normalized).toDsl();
    final apiInput =
        '以下大事件已经由用户确认，必须逐字保留标题与概要，不得改写、增删或调整顺序：\n'
        '$confirmed\n'
        '请为每个大事件补写小事件，输出完整结果；小事件数量按用户要求决定。';
    await _sendPhase(
      apiInput,
      settings,
      phase: 'minors',
      checkpoint: false,
      visibleText: '已确认大事件，继续生成小事件',
      confirmedMajors: normalized,
    );
  }

  OutlineRestructureMessage? _messageById(int id) {
    for (final m in messages) {
      if (m.id == id) return m;
    }
    return null;
  }

  ({OutlineRestructureResult? result, String error}) _parseForPhase(
    String raw,
    String phase,
  ) {
    if (phase == 'majors') {
      return service.parseResult(raw, expectsMajor: true, allowMinor: false);
    }
    if (phase == 'minors') {
      return service.parseResult(raw, expectsMajor: true, allowMinor: true);
    }
    return service.parseResult(
      raw,
      expectsMajor: scope.hasMajor,
      allowMinor: scope.hasMinor,
    );
  }

  String? _countMismatch(
    OutlineRestructureResult result, {
    required String phase,
    required int? requestedMajorCount,
    required int? requestedMinorCount,
  }) {
    if (phase != 'minors' &&
        requestedMajorCount != null &&
        result.majorCount != requestedMajorCount) {
      return '要求 $requestedMajorCount 个大事件，实际 ${result.majorCount} 个';
    }
    if (requestedMinorCount != null &&
        result.minorCount != requestedMinorCount) {
      return '要求 $requestedMinorCount 个小事件，实际 ${result.minorCount} 个';
    }
    return null;
  }

  /// 从用户本轮要求里解析「N 个大事件 / N 个小事件」。
  ///
  /// 只认明确带类型的数量，避免把「第 5 个事件」误当成数量要求。
  ({int? major, int? minor}) _requestedCounts(String text) {
    final pattern = RegExp(r'(\d+|[一二两三四五六七八九十百]+)\s*个?\s*(大事件|小事件)');
    int? major;
    int? minor;
    for (final m in pattern.allMatches(text)) {
      // 「第 5 个大事件」是在指序号，不是要求生成 5 个。
      if (m.start > 0 && text.substring(m.start - 1, m.start) == '第') continue;
      final raw = m.group(1) ?? '';
      final n = int.tryParse(raw) ?? _chineseNumber(raw);
      if (n == null || n <= 0) continue;
      if (m.group(2) == '大事件') {
        major = n;
      } else {
        minor = n;
      }
    }
    return (major: major, minor: minor);
  }

  int? _chineseNumber(String raw) {
    const digits = {
      '一': 1,
      '二': 2,
      '两': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
      '十': 10,
    };
    if (raw.isEmpty) return null;
    if (raw == '十') return 10;
    if (raw.length == 1) return digits[raw];
    // 十一 ~ 十九 / 二十 ~ 九十九
    if (raw.endsWith('十')) {
      final tens = digits[raw[0]];
      return tens == null ? null : tens * 10;
    }
    final idx = raw.indexOf('十');
    if (idx >= 0) {
      if (idx == 0) {
        final ones = digits[raw.substring(1)];
        return ones == null ? null : 10 + ones;
      }
      final tens = digits[raw.substring(0, idx)];
      final ones = digits[raw.substring(idx + 1)];
      if (tens == null) return null;
      return tens * 10 + (ones ?? 0);
    }
    final digitsOnly = raw.split('').map((e) => digits[e]).toList();
    if (digitsOnly.any((e) => e == null)) return null;
    var value = 0;
    for (final d in digitsOnly) {
      value = value * 10 + d!;
    }
    return value;
  }

  Future<void> _sendPhase(
    String text,
    ({String apiKey, ChapterSetting chapterSetting}) settings, {
    required String phase,
    required bool checkpoint,
    String? visibleText,
    List<OutlineRestructureEvent>? confirmedMajors,
    int? requestedMajorCount,
    int? requestedMinorCount,
  }) async {
    _thinkingEnabled = settings.chapterSetting.enableThinking;
    usage.setCompacting(true);
    _safeNotify();
    final compacted = await compactAiHistory(
      history: [
        for (final m in messages.skip(_summaryCount.clamp(0, messages.length)))
          AiChatTurn(isUser: m.isUser, content: m.content),
      ],
      existingSummary: _summary,
      maxTokens: settings.chapterSetting.maxTokens,
      window: ChatContextBudget.defaultWindow,
      complete: (msgs) => service.chatOnce(
        apiKey: settings.apiKey,
        apiParams: {
          'model': settings.chapterSetting.model,
          'temperature': 0.3,
          'max_tokens': 2048,
          'thinking': {'type': 'disabled'},
        },
        messages: msgs,
      ),
    );
    if (_disposed) return;
    usage.setCompacting(false);
    if (compacted.compactedCount > 0) {
      _summary = compacted.summary;
      _summaryCount = (_summaryCount + compacted.compactedCount).clamp(
        0,
        messages.length,
      );
      usage.markCompacted(compacted.compactedCount);
    }

    final user = OutlineRestructureMessage.user(
      _nextMessageId++,
      visibleText ?? text,
    );
    final assistant = OutlineRestructureMessage.assistant(_nextMessageId++)
      ..streaming = true
      ..stage = phase == 'minors' ? 'minors' : 'thinking';
    final history = messages.sublist(_summaryCount.clamp(0, messages.length));
    messages
      ..add(user)
      ..add(assistant);
    _safeNotify();

    final response = await _runRequest(
      input: text,
      phase: phase,
      history: history,
      settings: settings,
      assistant: assistant,
      requestedMajorCount: requestedMajorCount,
      requestedMinorCount: requestedMinorCount,
    );
    if (response.cancelled || _disposed) return;

    chatting = false;
    _cancelToken = null;
    assistant.streaming = false;
    var raw = response.raw;
    if (raw.isEmpty) {
      assistant.error = true;
      assistant.content = response.error.isEmpty
          ? '未获取到重构结果，请重试'
          : response.error;
      error = '';
      _safeNotify();
      return;
    }

    var parsed = _parseForPhase(raw, phase);
    if (parsed.result == null) {
      assistant.error = true;
      assistant.content = '生成结果格式不正确：${parsed.error}';
      assistant.apiContent = raw;
      _safeNotify();
      return;
    }
    var result = parsed.result!;

    // 用户明确要求「5 个大事件 / 3 个小事件」时，模型偶尔只输出一个。
    // 第一次数量不符时自动补一轮明确的校正请求，仍不符才报错。
    var mismatch = _countMismatch(
      result,
      phase: phase,
      requestedMajorCount: requestedMajorCount,
      requestedMinorCount: requestedMinorCount,
    );
    if (mismatch != null) {
      assistant.raw = '';
      assistant.thinking = '';
      assistant.stage = phase == 'minors' ? 'minors' : 'thinking';
      assistant.streaming = true;
      _safeNotify();
      final correction =
          '$text\n\n'
          '【数量校正】上一轮结果不符合数量要求：$mismatch。'
          '请重新输出完整结果，严格按用户要求的数量输出，不能少写。';
      final retry = await _runRequest(
        input: correction,
        phase: phase,
        history: history,
        settings: settings,
        assistant: assistant,
        requestedMajorCount: requestedMajorCount,
        requestedMinorCount: requestedMinorCount,
      );
      if (retry.cancelled || _disposed) return;
      chatting = false;
      _cancelToken = null;
      assistant.streaming = false;
      raw = retry.raw;
      if (raw.isEmpty) {
        assistant.error = true;
        assistant.content = '数量校正后未获取到结果，请重试';
        _safeNotify();
        return;
      }
      parsed = _parseForPhase(raw, phase);
      if (parsed.result == null) {
        assistant.error = true;
        assistant.content = '数量校正后格式不正确：${parsed.error}';
        assistant.apiContent = raw;
        _safeNotify();
        return;
      }
      result = parsed.result!;
      mismatch = _countMismatch(
        result,
        phase: phase,
        requestedMajorCount: requestedMajorCount,
        requestedMinorCount: requestedMinorCount,
      );
      if (mismatch != null) {
        assistant.error = true;
        assistant.content = '模型没有按要求的数量输出：$mismatch。请再发一次或缩小范围';
        assistant.apiContent = raw;
        _safeNotify();
        return;
      }
    }

    if (phase == 'minors' && confirmedMajors != null) {
      final gotMajors = result.events.where((e) => e.isMajor).toList();
      var sameMajors = gotMajors.length == confirmedMajors.length;
      if (sameMajors) {
        for (var i = 0; i < confirmedMajors.length; i++) {
          if (gotMajors[i].title.trim() != confirmedMajors[i].title ||
              gotMajors[i].summary.trim() != confirmedMajors[i].summary) {
            sameMajors = false;
            break;
          }
        }
      }
      if (!sameMajors) {
        assistant.error = true;
        assistant.content = '模型改写了已确认的大事件，本次结果不采用；请重新生成小事件';
        assistant.apiContent = raw;
        _safeNotify();
        return;
      }
    }

    assistant.result = result;
    assistant.apiContent = result.toDsl();
    if (phase == 'majors' && checkpoint) {
      assistant.awaitingMajors = true;
      assistant.canApply = false;
      assistant.content = '大事件检查点：已生成 ${result.majorCount} 个大事件';
      _checkpointMessageId = assistant.id;
      _checkpointDone = false;
    } else {
      assistant.awaitingMajors = false;
      assistant.canApply = true;
      assistant.content =
          '已生成 ${result.majorCount} 个大事件、${result.minorCount} 个小事件';
      _checkpointDone = true;
    }
    assistant.stage = 'done';
    _safeNotify();
  }

  Future<({String raw, String error, bool cancelled})> _runRequest({
    required String input,
    required String phase,
    required List<OutlineRestructureMessage> history,
    required ({String apiKey, ChapterSetting chapterSetting}) settings,
    required OutlineRestructureMessage assistant,
    int? requestedMajorCount,
    int? requestedMinorCount,
  }) async {
    final int seq = ++_chatSeq;
    chatting = true;
    error = '';
    _cancelToken = CancelToken();
    _safeNotify();

    final requestMessages = service.buildMessages(
      outline: edit.outline,
      scope: scope,
      history: history,
      userInput: input,
      phase: phase,
      summary: _summary,
      beforeMajorCount: _injectBeforeMajors,
      afterMajorCount: _injectAfterMajors,
      requestedMajorCount: requestedMajorCount,
      requestedMinorCount: requestedMinorCount,
    );
    usage.beginRequest(
      estimatedTokens: requestMessages.fold<int>(
        0,
        (sum, m) => sum + estimateMessageTokens(m['content'] as String?),
      ),
      window: ChatContextBudget.defaultWindow,
    );
    final apiParams = <String, dynamic>{
      'model': settings.chapterSetting.model,
      'temperature': settings.chapterSetting.temperature,
      'max_tokens': settings.chapterSetting.maxTokens,
      if (!settings.chapterSetting.enableThinking)
        'thinking': {'type': 'disabled'}
      else
        'reasoning_effort': settings.chapterSetting.reasoningEffort,
    };

    try {
      await service.streamChat(
        apiKey: settings.apiKey,
        // 必须显式打开流式：ApiService 只有在 apiParams['stream'] == true 时才走
        // SSE，否则会整段等非流式返回——界面上只有一个转圈，看不到思考与方案。
        apiParams: {...apiParams, 'stream': true},
        messages: requestMessages,
        cancelToken: _cancelToken,
        onChunk: (chunk) {
          if (seq != _chatSeq) return;
          usage.capture(chunk);
          final choices = chunk['choices'] as List?;
          if (choices == null || choices.isEmpty) return;
          final delta = choices[0]['delta'] as Map<String, dynamic>?;
          if (delta == null) return;
          final content = delta['content'] as String?;
          if (content != null && content.isNotEmpty) {
            assistant.raw += content;
            if (phase == 'majors') {
              assistant.stage = 'majors';
            } else if (phase == 'minors') {
              assistant.stage = 'minors';
            } else if (assistant.raw.contains('@@MINOR')) {
              assistant.stage = 'minors';
            } else if (assistant.raw.contains('@@MAJOR')) {
              assistant.stage = 'majors';
            }
          }
          final reasoning = delta['reasoning_content'] as String?;
          if (reasoning != null && reasoning.isNotEmpty) {
            assistant.thinking += reasoning;
            if (assistant.raw.trim().isEmpty) assistant.stage = 'thinking';
          }
          _safeNotify();
        },
        onDone: () {},
        onError: (msg) {
          if (seq == _chatSeq && error.isEmpty) error = msg;
        },
      );
    } catch (e) {
      if (seq == _chatSeq && error.isEmpty) {
        error = e.toString().replaceFirst('Exception: ', '');
      }
    }

    if (seq != _chatSeq) {
      return (raw: '', error: '', cancelled: true);
    }

    // 流式没拿到内容时回退一次非流式，和章节链路一致
    if (assistant.raw.trim().isEmpty) {
      try {
        final fallback = await service.chatOnce(
          apiKey: settings.apiKey,
          apiParams: apiParams,
          messages: requestMessages,
        );
        if (fallback.isNotEmpty) assistant.raw = fallback;
      } catch (_) {}
    }
    if (seq != _chatSeq) {
      return (raw: '', error: '', cancelled: true);
    }
    return (raw: assistant.raw.trim(), error: error, cancelled: false);
  }

  void stop() {
    if (!chatting) return;
    _chatSeq++;
    _cancelToken?.cancel();
    _cancelToken = null;
    for (final m in messages) {
      m.streaming = false;
    }
    chatting = false;
    _safeNotify();
  }

  void newConversation() {
    if (chatting) stop();
    messages.clear();
    error = '';
    _checkpointMessageId = null;
    _checkpointDone = false;
    _summary = '';
    _summaryCount = 0;
    usage.resetSession();
    _safeNotify();
  }

  void markApplied(int id) {
    for (final m in messages) {
      m.applied = m.id == id;
    }
    _safeNotify();
  }

  bool get hasMessages => messages.isNotEmpty;

  bool get canStart => !chatting && error.isEmpty;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelToken?.cancel();
    super.dispose();
  }
}
