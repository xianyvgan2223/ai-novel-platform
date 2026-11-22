import 'package:deepseekapp/features/chat/presentation/widgets/streaming_markdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';

/// 流式 Markdown 的块级增量：完成的块只解析一次，尾部保持普通 Text。
void main() {
  Future<void> pump(WidgetTester tester, String text) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: StreamingMarkdown(text)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('只有完整块进入 Markdown，尾部保持普通 Text', (tester) async {
    await pump(tester, '第一段\n\n第二段');

    // 第一个空行把“第一段”提交为一个 Markdown 块，第二段还在尾部
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == '第二段'),
      findsOneWidget,
    );
    // 流式过程中不使用 SelectableText
    expect(find.byType(SelectableText), findsNothing);

    // 再来一个空行：第二段提交，尾部换成第三段
    await pump(tester, '第一段\n\n第二段\n\n第三段');
    expect(find.byType(MarkdownBody), findsNWidgets(2));
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == '第三段'),
      findsOneWidget,
    );
  });

  testWidgets('代码围栏内的空行不会被当成块边界', (tester) async {
    await pump(tester, '```\n第一行\n\n第二行\n```');
    expect(find.byType(MarkdownBody), findsNothing);

    // 围栏闭合后再出现空行，整个代码块一次性提交
    await pump(tester, '```\n第一行\n\n第二行\n```\n\n后续');
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == '后续'),
      findsOneWidget,
    );
  });

  testWidgets('追加普通文字不会重复提交旧块', (tester) async {
    await pump(tester, '第一段\n\n第二段');
    expect(find.byType(MarkdownBody), findsOneWidget);

    await pump(tester, '第一段\n\n第二段继续');
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Text && w.data == '第二段继续'),
      findsOneWidget,
    );
  });
}
