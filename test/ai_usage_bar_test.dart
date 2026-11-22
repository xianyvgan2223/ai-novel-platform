import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/chat/application/ai_usage_tracker.dart';
import 'package:deepseekapp/features/chat/presentation/widgets/ai_usage_bar.dart';

void main() {
  testWidgets('用量条显示上下文、缓存与压缩条数', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiUsageBar(
            usage: const AiUsageSnapshot(
              tokens: 12000,
              window: 1000000,
              cache: 75,
              compacted: 6,
              compacting: false,
            ),
          ),
        ),
      ),
    );
    expect(find.text('上下文'), findsOneWidget);
    expect(find.text('缓存'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(find.text('已压缩'), findsOneWidget);
    expect(find.text('6 条'), findsOneWidget);
    expect(find.text('12.0K / 1.0M'), findsOneWidget);
  });
}
