import 'chat_context_budget.dart';

/// 一个待压缩的对话回合（只保留压缩需要的角色与正文）。
class AiChatTurn {
  final bool isUser;
  final String content;

  const AiChatTurn({required this.isUser, required this.content});
}

class AiCompactionResult {
  final String summary;
  final int compactedCount;

  const AiCompactionResult({
    required this.summary,
    required this.compactedCount,
  });
}

/// 按聊天页同一套上下文预算压缩一段历史。
///
/// - 阈值与保留比例来自 [ChatContextBudget]；
/// - 只压缩 [history] 中最旧的一段，保留最近约 16%；
/// - 已有 [existingSummary] 会并入新摘要；
/// - [complete] 由各页面注入（不同页面共用不同 API Key / 模型参数），
///   返回一份结构化检查点；失败时返回原摘要、0 条压缩。
Future<AiCompactionResult> compactAiHistory({
  required List<AiChatTurn> history,
  required String existingSummary,
  required int maxTokens,
  required int window,
  required Future<String> Function(List<Map<String, dynamic>> messages)
  complete,
}) async {
  if (history.isEmpty) {
    return AiCompactionResult(summary: existingSummary, compactedCount: 0);
  }
  final budget = ChatContextBudget.of(maxTokens: maxTokens, window: window);
  final tokens = [
    for (final turn in history) estimateMessageTokens(turn.content),
  ];
  var estimate = tokens.fold<int>(0, (a, b) => a + b);
  if (existingSummary.trim().isNotEmpty) {
    estimate += estimateMessageTokens(existingSummary);
  }
  if (!budget.needsCompaction(estimate)) {
    return AiCompactionResult(summary: existingSummary, compactedCount: 0);
  }

  final keepFrom = ChatContextBudget.keepFrom(tokens, budget.retain);
  if (keepFrom <= 0) {
    return AiCompactionResult(summary: existingSummary, compactedCount: 0);
  }
  final toCompact = history.sublist(0, keepFrom);
  if (toCompact.isEmpty) {
    return AiCompactionResult(summary: existingSummary, compactedCount: 0);
  }

  final buffer = StringBuffer();
  if (existingSummary.trim().isNotEmpty) {
    buffer.writeln('【更早的检查点】\n$existingSummary\n');
  }
  buffer.writeln('【需要并入检查点的对话】');
  for (final turn in toCompact) {
    final role = turn.isUser ? '用户' : '助手';
    final content = turn.content.length > 4000
        ? '${turn.content.substring(0, 4000)}…'
        : turn.content;
    buffer.writeln('$role：$content');
  }
  buffer.writeln('\n请输出合并后的完整检查点。');

  final summaryMessages = <Map<String, dynamic>>[
    {
      'role': 'system',
      'content':
          '你是一个会话压缩引擎。把上面的对话压缩成一份结构化检查点，'
          '让另一个模型在没有原始历史的情况下也能继续工作。'
          '只输出下面的 Markdown 结构，每个小节都要保留；没有内容写「无」。\n\n'
          '## 用户目标与要求\n- [用户最初和变化后的目标]\n'
          '## 已确认的设定与事实\n- [关键结论、人物、偏好]\n'
          '## 已完成与进行中的事\n- [做到哪一步、下一步做什么]\n'
          '## 关键约束\n- [用户明确要求或禁止的事项]\n\n'
          '规则：保留准确的时间、数字与专有名词，不要编造；不要提到「压缩」这件事；'
          '如果对话里已有 <compacted-summary>，把它当作更早的检查点合并进来。',
    },
    {'role': 'user', 'content': buffer.toString()},
  ];

  try {
    final content = (await complete(summaryMessages)).trim();
    if (content.isEmpty) {
      return AiCompactionResult(summary: existingSummary, compactedCount: 0);
    }
    return AiCompactionResult(
      summary: content,
      compactedCount: toCompact.length,
    );
  } catch (_) {
    // 压缩失败按原样发送，不阻断对话
    return AiCompactionResult(summary: existingSummary, compactedCount: 0);
  }
}
