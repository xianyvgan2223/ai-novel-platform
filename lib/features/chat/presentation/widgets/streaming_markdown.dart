// 流式 Markdown 的块级增量渲染。
//
// 背景：flutter_markdown_plus 的 MarkdownBody 每次 data 变化都会从头解析整段
// Markdown。聊天流式输出时文本每个分片都在增长，直接全量解析会让长回答越写
// 越卡（接近 O(n²)）。
//
// 这里把文本切成「已完成的块」和「未完成的尾部」：
// - 已完成的块只解析一次，缓存在 _blocks 里；
// - 尾部用普通 Text 显示（不做 Markdown 解析、不可选择）；
// - 只有新一轮文本不再以旧文本为前缀时才整体重置缓存。
//
// 这只用于流式过程的临时展示；最终消息仍由 MessageBubble 对完整原文重新
// 渲染一次 Markdown，保证最终结果与完整解析一致。
import 'package:flutter/material.dart';

import '../../../../core/theme/app_palette.dart';
import '../markdown_cleaner.dart';
import 'chat_markdown.dart';

/// 增量渲染中的流式 Markdown。
class StreamingMarkdown extends StatefulWidget {
  const StreamingMarkdown(this.text, {super.key});

  final String text;

  @override
  State<StreamingMarkdown> createState() => _StreamingMarkdownState();
}

class _StreamingMarkdownState extends State<StreamingMarkdown> {
  final List<Widget> _blocks = <Widget>[];

  /// 已经提交到 _blocks 的源码偏移；尾部从它开始，始终在代码围栏之外。
  int _committed = 0;

  /// 上一次收到的完整文本，用于判断是不是追加写入。
  String _source = '';

  @override
  void initState() {
    super.initState();
    _consume(widget.text);
  }

  @override
  void didUpdateWidget(StreamingMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _consume(widget.text);
  }

  void _consume(String text) {
    // 正常流式是追加：新文本以旧文本为前缀。重试 / 阶段回退时长度可能缩短
    // 或内容变化，这时丢弃旧块从头再来，避免缓存块和当前文本错位。
    final reset =
        text.length < _committed ||
        (_source.isNotEmpty && !text.startsWith(_source));
    if (reset) {
      _blocks.clear();
      _committed = 0;
    }
    _source = text;

    // 从尾部起点重新扫描。_committed 一定落在代码围栏外，所以这里从
    // inFence=false 开始即可；扫描状态只服务本次 build，不跨更新保存。
    var lineStart = _committed;
    var inFence = false;
    String? fence;

    while (lineStart < text.length) {
      final lineEnd = text.indexOf('\n', lineStart);
      if (lineEnd < 0) break; // 最后一行还没换行，留在尾部
      final line = text.substring(lineStart, lineEnd);

      if (inFence) {
        if (_closesFence(line, fence!)) {
          inFence = false;
          fence = null;
        }
      } else {
        final marker = _opensFence(line);
        if (marker != null) {
          inFence = true;
          fence = marker;
        } else if (line.trim().isEmpty) {
          // 空行是安全的块边界；代码围栏内部不走这里。
          final block = text.substring(_committed, lineStart).trim();
          if (block.isNotEmpty) {
            _blocks.add(ChatMarkdown(block, selectable: false));
          }
          _committed = lineEnd + 1;
        }
      }
      lineStart = lineEnd + 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tail = _committed <= widget.text.length
        ? widget.text.substring(_committed)
        : '';
    final tailText = stripMarkdownForChat(tail);

    if (_blocks.isEmpty && tailText.isEmpty) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._blocks,
        if (tailText.isNotEmpty)
          Text(
            tailText,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: p.bubbleAssistantText,
            ),
          ),
      ],
    );
  }

  static final RegExp _fenceOpen = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})');

  static String? _opensFence(String line) {
    final match = _fenceOpen.firstMatch(line);
    return match?.group(1);
  }

  static bool _closesFence(String line, String opener) {
    final trimmed = line.trimLeft();
    final char = opener[0];
    var count = 0;
    while (count < trimmed.length && trimmed[count] == char) {
      count++;
    }
    if (count < opener.length) return false;
    return trimmed.substring(count).trim().isEmpty;
  }
}
