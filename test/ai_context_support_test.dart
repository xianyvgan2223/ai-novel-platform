import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/chat/application/ai_context_compactor.dart';
import 'package:deepseekapp/features/chat/application/ai_usage_tracker.dart';

void main() {
  test('usage 分片只计一次，缓存率按会话累计', () {
    final tracker = AiUsageTracker()
      ..beginRequest(estimatedTokens: 100, window: 1000);
    tracker.capture({
      'usage': {
        'prompt_tokens': 100,
        'completion_tokens': 10,
        'prompt_cache_hit_tokens': 60,
      },
    });
    // 同一次请求重复携带 usage：不能重复累计
    tracker.capture({
      'usage': {'prompt_tokens': 100, 'prompt_cache_hit_tokens': 60},
    });
    expect(tracker.displayContextTokens, 100);
    expect(tracker.cachePercent, 60);

    tracker.beginRequest(estimatedTokens: 200, window: 1000);
    tracker.capture({
      'usage': {
        'prompt_tokens': 200,
        'completion_tokens': 5,
        'prompt_cache_hit_tokens': 100,
      },
    });
    expect(tracker.cachePercent, 53); // (60+100)/(100+200)
  });

  test('压缩后保留摘要并报告压缩条数', () async {
    final history = [
      for (var i = 0; i < 8; i++)
        AiChatTurn(isUser: i.isEven, content: '第 $i 条' * 40),
    ];
    var called = 0;
    final result = await compactAiHistory(
      history: history,
      existingSummary: '',
      maxTokens: 100,
      window: 2000,
      complete: (messages) async {
        called++;
        return '## 用户目标\n测试';
      },
    );
    expect(called, 1);
    expect(result.compactedCount, greaterThan(0));
    expect(result.summary, contains('用户目标'));
  });
}
