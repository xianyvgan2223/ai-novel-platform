import 'package:flutter/material.dart';
import 'package:deepseekapp/core/config/route_names.dart';
import 'package:deepseekapp/core/theme/app_palette.dart';
import 'package:deepseekapp/features/chat/presentation/widgets/ai_usage_bar.dart';

import '../../controller/outline_edit_controller.dart';
import '../../controller/outline_restructure_controller.dart';
import '../../model/outline_restructure_models.dart';
import '../page/outline_edit_ai_setting_page.dart';

/// 「事件重构」对话页。
///
/// 选区在进入页面时由 [OutlineRestructureController.buildScope] 固定：
/// 范围外的大事件只读注入，范围内的事件由 AI 先重构大事件、再重构小事件。
/// 每一轮助手结果都是一版完整候选，点「选择这一版」直接应用并返回编辑页。
class OutlineRestructurePage extends StatefulWidget {
  final OutlineEditController editController;
  final OutlineRestructureController controller;

  const OutlineRestructurePage({
    super.key,
    required this.editController,
    required this.controller,
  });

  @override
  State<OutlineRestructurePage> createState() => _OutlineRestructurePageState();
}

class _OutlineRestructurePageState extends State<OutlineRestructurePage> {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final FocusNode _inputFocus = FocusNode();
  bool _scopeCollapsed = false;

  OutlineRestructureController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pos = _scrollCtrl.hasClients ? _scrollCtrl.position : null;
      if (pos == null) return;
      if (pos.pixels >= pos.maxScrollExtent - 120 || _controller.chatting) {
        _scrollToBottom();
      }
    });
  }

  void _scrollToBottom() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      _scrollCtrl.position.maxScrollExtent,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  void _send([String? text]) {
    if (_controller.chatting) return;
    final content = (text ?? _inputCtrl.text).trim();
    if (content.isEmpty) return;
    if (text == null) _inputCtrl.clear();
    _controller.send(content);
    _scrollToBottom();
  }

  void _start() => _send(_controller.initialPrompt);

  Future<void> _newConversation() async {
    if (!_controller.hasMessages) return;
    final p = context.palette;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('开新对话'),
        content: const Text('当前重构对话会被清空，已应用到编辑页的内容不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: p.textTertiary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('开新对话'),
          ),
        ],
      ),
    );
    if (ok == true) _controller.newConversation();
  }

  /// 已写正文的事件数量：结构变了再保存会删除这些正文，选择前要说明。
  int get _bodyCount =>
      widget.editController.drafts.where((d) => d.hasContent).length;

  bool _sameShape(OutlineRestructureResult result) {
    final current = _controller.scope.selectedEvents;
    if (result.events.length != current.length) return false;
    for (var i = 0; i < current.length; i++) {
      if (result.events[i].isMajor != current[i].isMajor) return false;
    }
    return true;
  }

  Future<void> _select(OutlineRestructureMessage message) async {
    final result = message.result;
    if (result == null || message.streaming || !message.canApply) return;
    if (!_sameShape(result) && _bodyCount > 0) {
      final p = context.palette;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('会删除已写正文'),
          content: Text(
            '这一版改变了事件数量或大小事件类型，范围内有 $_bodyCount 个事件已写正文；'
            '应用并保存后，旧结构对应的正文会被删除。建议先返回编辑页备份或确认。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('取消', style: TextStyle(color: p.textTertiary)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('仍然选择'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    final error = widget.editController.applyRestructure(
      scope: _controller.scope,
      result: result,
    );
    if (!mounted) return;
    if (error.isNotEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('应用失败：$error')));
      return;
    }
    _controller.markApplied(message.id);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: p.surface,
            elevation: 0.5,
            titleSpacing: 0,
            title: const Text(
              '事件重构',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            actions: [
              IconButton(
                tooltip: 'AI 设置',
                icon: Icon(Icons.tune_rounded, size: 20, color: p.textTertiary),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    settings: const RouteSettings(
                      name: kOutlineEditAiSettingsRouteName,
                    ),
                    builder: (_) => const OutlineEditAiSettingPage(),
                  ),
                ),
              ),
              IconButton(
                tooltip: '开新对话',
                icon: Icon(
                  Icons.add_comment_outlined,
                  size: 20,
                  color: p.textTertiary,
                ),
                onPressed: _controller.chatting ? null : _newConversation,
              ),
              IconButton(
                tooltip: '关闭',
                icon: Icon(Icons.close, size: 20, color: p.textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          body: Column(
            children: [
              _buildScopeCard(),
              const Divider(height: 1),
              Expanded(
                child: _controller.hasMessages
                    ? _buildMessages()
                    : _buildIntro(),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: AiUsageBar(usage: _controller.usage.snapshot),
              ),
              if (_controller.error.isNotEmpty) _buildError(),
              if (!_controller.hasMessages)
                _buildStartBar()
              else
                _buildQuickPrompts(),
              _buildInput(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildScopeCard() {
    final p = context.palette;
    final scope = _controller.scope;
    final majors = scope.selectedEvents.where((e) => e.isMajor).length;
    final minors = scope.selectedCount - majors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      color: p.accentSoft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.account_tree_outlined, size: 15, color: p.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '重构范围：${scope.rangeLabel} · $majors 个大事件 / $minors 个小事件',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
              ),
              IconButton(
                tooltip: _scopeCollapsed ? '展开重构范围' : '收起重构范围',
                icon: Icon(
                  _scopeCollapsed ? Icons.expand_more : Icons.expand_less,
                  size: 18,
                ),
                color: p.textTertiary,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                onPressed: () =>
                    setState(() => _scopeCollapsed = !_scopeCollapsed),
              ),
            ],
          ),
          if (!_scopeCollapsed) ...[
            const SizedBox(height: 4),
            Text(
              scope.hasMajor
                  ? (scope.hasMinor
                        ? '先重构大事件，再写每个大事件名下的小事件；范围外只读。'
                        : '只重构所选大事件（标题与概要），不会补写或改动原有小事件。')
                  : '只重构所选小事件，以其所属大事件为基准；不新增大事件。',
              style: TextStyle(
                fontSize: 11,
                height: 1.5,
                color: p.textTertiary,
              ),
            ),
            if (!scope.hasMajor && scope.parentMajor != null) ...[
              const SizedBox(height: 3),
              Text(
                '所属大事件：${scope.parentMajor!.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: p.textSecondary,
                ),
              ),
            ],
            if (_bodyCount > 0) ...[
              const SizedBox(height: 4),
              Text(
                '注意：范围内有 $_bodyCount 个事件已写正文，改变结构后保存会删除对应正文。',
                style: TextStyle(fontSize: 11, height: 1.5, color: p.warning),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildIntro() {
    final p = context.palette;
    final scope = _controller.scope;
    return ListView(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      children: [
        Icon(Icons.auto_awesome, size: 32, color: p.accent),
        const SizedBox(height: 10),
        Text(
          '把这一段重新设计一遍',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          scope.hasMajor
              ? (scope.hasMinor
                    ? 'AI 会读取范围内的事件、范围前后的 ${scope.beforeMajors.length + scope.afterMajors.length} 个大事件，'
                          '先给出大事件，再补每个大事件的小事件。每一轮回答都可以选择并回到编辑页。'
                    : 'AI 只改写所选大事件的标题与概要，并读取范围前后的大事件保持衔接；'
                          '原有小事件保持不动，不会补写新的一套。')
              : 'AI 会读取范围内的小事件、所属大事件，以及范围前后的 ${scope.beforeMajors.length + scope.afterMajors.length} 个大事件；'
                    '只重构这些小事件。每一轮回答都可以选择并回到编辑页。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, height: 1.6, color: p.textTertiary),
        ),
        const SizedBox(height: 18),
        _contextLine('范围之前', scope.beforeMajors.length, scope.beforeMajors),
        _contextLine('范围之后', scope.afterMajors.length, scope.afterMajors),
      ],
    );
  }

  Widget _contextLine(
    String label,
    int count,
    List<OutlineRestructureEvent> majors,
  ) {
    final p = context.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          Text(
            '$label大事件',
            style: TextStyle(fontSize: 12, color: p.textSecondary),
          ),
          const Spacer(),
          Text(
            count == 0 ? '无' : '$count 个',
            style: TextStyle(fontSize: 12, color: p.textTertiary),
          ),
          if (majors.isNotEmpty) ...[
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                majors.last.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 11, color: p.textTertiary),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMessages() {
    final p = context.palette;
    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      itemCount: _controller.messages.length,
      itemBuilder: (context, index) {
        final msg = _controller.messages[index];
        if (msg.isUser) {
          return Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(bottom: 10, left: 40),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: p.bubbleUser,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(
                msg.content,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: p.bubbleUserText,
                ),
              ),
            ),
          );
        }
        return Align(
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(bottom: 10, right: 16),
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
            decoration: BoxDecoration(
              color: p.bubbleAssistant,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: msg.hasResult ? p.borderStrong : p.border,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (msg.streaming)
                  _buildStreaming(msg)
                else if (msg.error)
                  Text(
                    msg.content,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.55,
                      color: p.danger,
                    ),
                  )
                else if (msg.hasResult) ...[
                  Text(
                    msg.awaitingMajors
                        ? '大事件检查点 · 修改后继续'
                        : '重构方案 · ${msg.content}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.accent,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (msg.awaitingMajors)
                    _MajorCheckpointEditor(
                      key: ValueKey('checkpoint-${msg.id}'),
                      majors: msg.result!.events,
                      busy: _controller.chatting,
                      onContinue: (majors) =>
                          _controller.continueWithMajors(msg.id, majors),
                    )
                  else ...[
                    _buildCandidate(msg.result!),
                    if (msg.canApply) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: msg.streaming
                                ? null
                                : () => _select(msg),
                            icon: const Icon(
                              Icons.check_circle_outline,
                              size: 15,
                            ),
                            label: Text(msg.applied ? '已应用，再次选择' : '选择这一版'),
                            style: TextButton.styleFrom(
                              foregroundColor: p.accent,
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ] else
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          '大事件已确认，正在补小事件…',
                          style: TextStyle(fontSize: 11, color: p.textTertiary),
                        ),
                      ),
                  ],
                ] else
                  SelectableText(
                    msg.content,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.55,
                      color: p.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStreaming(OutlineRestructureMessage msg) {
    final p = context.palette;
    final majors = '@@MAJOR'.allMatches(msg.raw).length;
    final minors = '@@MINOR'.allMatches(msg.raw).length;
    final label = switch (msg.stage) {
      'thinking' => '正在思考重构方案…',
      'majors' => majors == 0 ? '正在重构大事件…' : '正在重构大事件…（$majors 个）',
      'minors' => minors == 0 ? '正在重构小事件…' : '正在重构小事件…（$minors 个）',
      _ => '正在生成重构方案…',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 12, color: p.textTertiary),
              ),
            ),
          ],
        ),
        if (msg.thinking.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 190),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: p.surfaceMuted,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: p.border),
            ),
            child: SingleChildScrollView(
              child: Text(
                msg.thinking,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  color: p.textSecondary,
                ),
              ),
            ),
          ),
        ],
        if (_streamPreview(msg.raw).isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 170),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: p.border),
            ),
            child: SingleChildScrollView(
              child: Text(
                _streamPreview(msg.raw),
                style: TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  color: p.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 流式过程中的可见预览：把 DSL 的 T:/S: 行转成「大事件/小事件」文本，
  /// 让用户在大事件 / 小事件生成时就能看到当前方案，而不是只有一个转圈。
  String _streamPreview(String raw) {
    final events = <String>[];
    var type = '';
    for (final line in raw.split('\n')) {
      final t = line.trim();
      if (t == '@@MAJOR') {
        type = '大事件';
        continue;
      }
      if (t == '@@MINOR') {
        type = '小事件';
        continue;
      }
      if (t == '@@END') continue;
      if (t.startsWith('T:')) {
        events.add('$type：${t.substring(2).trim()}');
      } else if (t.startsWith('S:') && events.isNotEmpty) {
        final s = t.substring(2).trim();
        if (s.isNotEmpty) events[events.length - 1] += '\n  $s';
      }
    }
    if (events.isEmpty) return '';
    // 只展示最近几项，避免长段生成把气泡撑爆；完整结果在结束后展示。
    final start = events.length > 4 ? events.length - 4 : 0;
    return events.sublist(start).join('\n\n');
  }

  Widget _buildCandidate(OutlineRestructureResult result) {
    final p = context.palette;
    final rows = <Widget>[];
    for (final e in result.events) {
      rows.add(
        Padding(
          padding: EdgeInsets.only(left: e.isMajor ? 0 : 14, bottom: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: e.isMajor ? p.accentSoft : p.surfaceMuted,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      e.typeLabel,
                      style: TextStyle(
                        fontSize: 9.5,
                        color: e.isMajor ? p.accent : p.textTertiary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      e.title,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                e.summary,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
  }

  Widget _buildStartBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: _controller.canStart ? _start : null,
          child: Text(_controller.chatting ? '生成中…' : '开始重构'),
        ),
      ),
    );
  }

  Widget _buildQuickPrompts() {
    final p = context.palette;
    const prompts = ['冲突再强一点', '节奏更紧凑', '人物动机更合理', '减少重复信息'];
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        itemCount: prompts.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) => ActionChip(
          label: Text(prompts[index]),
          labelStyle: TextStyle(fontSize: 11, color: p.textSecondary),
          backgroundColor: p.surface,
          side: BorderSide(color: p.border),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          onPressed: _controller.chatting ? null : () => _send(prompts[index]),
        ),
      ),
    );
  }

  Widget _buildError() {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      color: p.danger.withValues(alpha: 0.08),
      child: Text(
        _controller.error,
        style: TextStyle(fontSize: 11.5, color: p.danger),
      ),
    );
  }

  Widget _buildInput() {
    final p = context.palette;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(top: BorderSide(color: p.border)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: _inputCtrl,
                focusNode: _inputFocus,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText: '描述这一版想怎么改…',
                  hintStyle: TextStyle(fontSize: 12, color: p.textTertiary),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  filled: true,
                  fillColor: p.surfaceMuted,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                ),
                style: TextStyle(fontSize: 13, color: p.textPrimary),
              ),
            ),
            const SizedBox(width: 4),
            _controller.chatting
                ? IconButton(
                    tooltip: '停止生成',
                    icon: Icon(Icons.stop_circle_outlined, color: p.danger),
                    onPressed: _controller.stop,
                  )
                : IconButton(
                    tooltip: '发送',
                    icon: Icon(Icons.arrow_upward, color: p.accent),
                    onPressed: () => _send(),
                  ),
          ],
        ),
      ),
    );
  }
}

/// 大事件检查点：每个大事件可改标题 / 概要，确认后再生成小事件。
class _MajorCheckpointEditor extends StatefulWidget {
  final List<OutlineRestructureEvent> majors;
  final bool busy;
  final Future<void> Function(List<OutlineRestructureEvent>) onContinue;

  const _MajorCheckpointEditor({
    super.key,
    required this.majors,
    required this.busy,
    required this.onContinue,
  });

  @override
  State<_MajorCheckpointEditor> createState() => _MajorCheckpointEditorState();
}

class _MajorCheckpointEditorState extends State<_MajorCheckpointEditor> {
  late List<TextEditingController> _titles;
  late List<TextEditingController> _summaries;

  @override
  void initState() {
    super.initState();
    _rebuildControllers();
  }

  @override
  void didUpdateWidget(covariant _MajorCheckpointEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.majors.length != widget.majors.length) {
      _disposeControllers();
      _rebuildControllers();
    }
  }

  void _rebuildControllers() {
    _titles = [
      for (final e in widget.majors) TextEditingController(text: e.title),
    ];
    _summaries = [
      for (final e in widget.majors) TextEditingController(text: e.summary),
    ];
  }

  void _disposeControllers() {
    for (final c in _titles) {
      c.dispose();
    }
    for (final c in _summaries) {
      c.dispose();
    }
  }

  @override
  void dispose() {
    _disposeControllers();
    super.dispose();
  }

  void _submit() {
    final events = <OutlineRestructureEvent>[];
    for (var i = 0; i < _titles.length; i++) {
      final title = _titles[i].text.trim();
      final summary = _summaries[i].text.trim();
      if (title.isEmpty || summary.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('第 ${i + 1} 个大事件还需要标题和概要'),
            duration: const Duration(seconds: 1),
          ),
        );
        return;
      }
      events.add(
        OutlineRestructureEvent(isMajor: true, title: title, summary: summary),
      );
    }
    widget.onContinue(events);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < widget.majors.length; i++) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 8),
              decoration: BoxDecoration(
                color: p.surfaceMuted,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: p.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '大事件 ${i + 1}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: p.accent,
                    ),
                  ),
                  const SizedBox(height: 3),
                  TextField(
                    controller: _titles[i],
                    style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '大事件标题',
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _summaries[i],
                    minLines: 2,
                    // 检查点生成完就完整展开：长概要直接铺开，方便查看和修改，
                    // 不用在 5 行的小框里上下滚动。
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: p.textSecondary,
                    ),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '大事件概要',
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: widget.busy ? null : _submit,
            child: const Text('用这版大事件生成小事件'),
          ),
        ),
      ],
    );
  }
}
