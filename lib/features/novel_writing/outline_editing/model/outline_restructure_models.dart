import '../../shared/domain/outline_chapter.dart';

/// 「事件重构」里的一条大纲事件：大事件或小事件，标题 / 概要都不带编号。
class OutlineRestructureEvent {
  final bool isMajor;
  final String title;
  final String summary;

  const OutlineRestructureEvent({
    required this.isMajor,
    required this.title,
    required this.summary,
  });

  factory OutlineRestructureEvent.fromChapter(OutlineChapter chapter) =>
      OutlineRestructureEvent(
        isMajor: chapter.eventType == 'major',
        title: chapter.eventTitle,
        summary: chapter.eventSummary,
      );

  String get typeLabel => isMajor ? '大事件' : '小事件';

  /// 参与模型请求的稳定文本格式。标题 / 概要不带编号，编号由 App 按最终
  /// 结构重新生成，避免模型把「大事件3」这类全局编号写进标题。
  String toDsl() {
    final buf = StringBuffer()
      ..writeln(isMajor ? '@@MAJOR' : '@@MINOR')
      ..writeln('T: $title');
    for (final line in summary.split('\n')) {
      if (line.trim().isNotEmpty) buf.writeln('S: ${line.trim()}');
    }
    return buf.toString();
  }
}

/// 一次重构生成的完整候选：事件按「大事件 -> 它名下的小事件」顺序排列。
class OutlineRestructureResult {
  final List<OutlineRestructureEvent> events;

  /// 模型给出的重构方案说明（3-6 条），用于在页面上展示“为什么这样改”。
  final String plan;

  const OutlineRestructureResult(this.events, {this.plan = ''});

  int get majorCount => events.where((e) => e.isMajor).length;

  int get minorCount => events.where((e) => !e.isMajor).length;

  bool get hasMajor => majorCount > 0;

  bool get hasMinor => events.any((e) => !e.isMajor);

  bool get isEmpty => events.isEmpty;

  String toDsl() {
    final buf = StringBuffer();
    if (plan.trim().isNotEmpty) {
      buf.writeln('@@PLAN');
      for (final line in plan.split('\n')) {
        if (line.trim().isNotEmpty) buf.writeln('P: ${line.trim()}');
      }
    }
    for (final e in events) {
      buf.write(e.toDsl());
    }
    buf.writeln('@@END');
    return buf.toString();
  }
}

/// 进入重构页时锁定的选区：哪些卡片、在正文中的起止序号、范围外的大事件。
///
/// 选区在进入页面时算好并固定。页面里的多轮对话始终围绕同一范围；
/// 返回编辑页应用时按 [selectedLocalIds] 找到当时那批卡片。
class OutlineRestructureScope {
  final List<int> selectedLocalIds;
  final int startEventIndex;

  /// 选区最后一个事件的全局序号（包含）
  final int endEventIndex;
  final List<OutlineRestructureEvent> selectedEvents;

  /// 选区是否包含大事件。为 false 时，选中的全是小事件，按所属大事件重构。
  final bool hasMajor;

  /// 只有小事件时，这些小事所属的大事件；其它情况为 null。
  final OutlineRestructureEvent? parentMajor;

  /// 选区之前 / 之后的全部大事件（按时间顺序），只读上下文。
  final List<OutlineRestructureEvent> beforeMajors;
  final List<OutlineRestructureEvent> afterMajors;

  const OutlineRestructureScope({
    required this.selectedLocalIds,
    required this.startEventIndex,
    required this.endEventIndex,
    required this.selectedEvents,
    required this.hasMajor,
    required this.parentMajor,
    required this.beforeMajors,
    required this.afterMajors,
  });

  int get selectedCount => selectedEvents.length;

  /// 选区里是否选到小事件。只选大事件时，重构只改大事件，不补写小事件。
  bool get hasMinor => selectedEvents.any((e) => !e.isMajor);

  String get rangeLabel {
    final first = startEventIndex;
    final last = endEventIndex;
    return first == last ? '第 $first 个事件' : '第 $first–$last 个事件';
  }
}

/// 重构对话里的一条消息。
///
/// [content] 只用于界面展示；[apiContent] 是下一轮请求里真正喂给模型的文本
/// （候选结果用完整 DSL）。两者分开，避免把界面上的“已生成 N 条”当成上下文。
class OutlineRestructureMessage {
  final int id;
  final bool isUser;

  /// 界面展示文本（用户输入 / 助手结果摘要 / 错误文案）
  String content;

  /// 请求历史里的助手文本；有 [result] 时优先用 result 的完整 DSL
  String apiContent;
  String thinking;

  /// 流式原始文本（只用于解析，不直接展示标签）
  String raw;
  bool streaming;
  bool error;
  bool applied;

  /// 大事件检查点：本轮只生成了大事件，等待用户修改 / 确认后继续小事件。
  bool awaitingMajors;

  /// 这轮结果能否直接应用到编辑页。大事件检查点只是中间结果，不能选。
  bool canApply;

  /// 生成阶段：thinking / majors / minors / done
  String stage;
  OutlineRestructureResult? result;

  OutlineRestructureMessage.user(this.id, this.content)
    : isUser = true,
      apiContent = content,
      thinking = '',
      raw = '',
      streaming = false,
      error = false,
      applied = false,
      awaitingMajors = false,
      canApply = false,
      stage = 'done',
      result = null;

  OutlineRestructureMessage.assistant(this.id)
    : isUser = false,
      content = '',
      apiContent = '',
      thinking = '',
      raw = '',
      streaming = false,
      error = false,
      applied = false,
      awaitingMajors = false,
      canApply = true,
      stage = 'done',
      result = null;

  bool get hasResult => result != null && !result!.isEmpty;
}
