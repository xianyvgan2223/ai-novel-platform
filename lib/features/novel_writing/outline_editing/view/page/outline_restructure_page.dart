import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  /// 生成期间每 500ms 刷新一次耗时，模型还没吐第一个字时也有可见反馈，
  /// 不会只剩一个转圈让人以为卡死。
  Timer? _tick;
  DateTime? _streamStart;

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
    _tick?.cancel();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncTicker();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pos = _scrollCtrl.hasClients ? _scrollCtrl.position : null;
      if (pos == null) return;
      if (pos.pixels >= pos.maxScrollExtent - 120 || _controller.chatting) {
        _scrollToBottom();
      }
    });
  }

  void _syncTicker() {
    if (_controller.chatting) {
      _streamStart ??= DateTime.now();
      _tick ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _tick?.cancel();
      _tick = null;
      _streamStart = null;
    }
  }

  String? get _elapsedLabel {
    final start = _streamStart;
    if (start == null) return null;
    final seconds = DateTime.now().difference(start).inSeconds;
    if (seconds <= 0) return null;
    if (seconds < 60) return '${seconds}s';
    return '${seconds ~/ 60}m${(seconds % 60).toString().padLeft(2, '0')}s';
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
    if (_scopeCollapsed) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
        color: p.accentSoft,
        child: Row(
          children: [
            Icon(Icons.account_tree_outlined, size: 14, color: p.accent),
            const SizedBox(width: 6),
            Text(
              '重构范围',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const Spacer(),
            IconButton(
              tooltip: '展开重构范围',
              icon: const Icon(Icons.expand_more, size: 18),
              color: p.textTertiary,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: () => setState(() => _scopeCollapsed = false),
            ),
          ],
        ),
      );
    }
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
                tooltip: '收起重构范围',
                icon: const Icon(Icons.expand_less, size: 18),
                color: p.textTertiary,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                onPressed: () => setState(() => _scopeCollapsed = true),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            scope.hasMajor
                ? (scope.hasMinor
                      ? '先重构大事件，再写每个大事件名下的小事件；范围外只读。'
                      : '只重构所选大事件（标题与概要），不会补写或改动原有小事件。')
                : '只重构所选小事件，以其所属大事件为基准；不新增大事件。',
            style: TextStyle(fontSize: 11, height: 1.5, color: p.textTertiary),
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
          if (_controller.maxInjectBeforeMajors > 0 ||
              _controller.maxInjectAfterMajors > 0) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  '注入大事件',
                  style: TextStyle(fontSize: 10.5, color: p.textTertiary),
                ),
                const SizedBox(width: 8),
                _InjectCountInput(
                  label: '前',
                  value: _controller.injectBeforeMajors,
                  max: _controller.maxInjectBeforeMajors,
                  onChanged: _controller.setInjectBeforeMajors,
                ),
                const SizedBox(width: 10),
                _InjectCountInput(
                  label: '后',
                  value: _controller.injectAfterMajors,
                  max: _controller.maxInjectAfterMajors,
                  onChanged: _controller.setInjectAfterMajors,
                ),
              ],
            ),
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
                  if ((msg.result!.plan.trim().isNotEmpty
                          ? msg.result!.plan
                          : msg.thinking)
                      .trim()
                      .isNotEmpty) ...[
                    _buildPlanCard(
                      msg.result!.plan.trim().isNotEmpty
                          ? msg.result!.plan
                          : msg.thinking,
                    ),
                    // 方案和思考都有时把思考收进可展开面板，生成完也能回看。
                    if (msg.result!.plan.trim().isNotEmpty &&
                        msg.thinking.trim().isNotEmpty)
                      _CollapsiblePanel(
                        label: '思考过程（${msg.thinking.characters.length} 字）',
                        icon: Icons.psychology_outlined,
                        text: msg.thinking,
                        background: p.surfaceMuted,
                        defaultExpanded: false,
                        selectable: true,
                      ),
                    const SizedBox(height: 8),
                  ],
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
    final elapsed = _elapsedLabel;
    final preview = _streamPreview(msg.raw);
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
                elapsed == null ? label : '$label $elapsed',
                style: TextStyle(fontSize: 12, color: p.textTertiary),
              ),
            ),
            if (msg.raw.trim().isNotEmpty)
              Text(
                '已接收 ${msg.raw.characters.length} 字',
                style: TextStyle(fontSize: 10.5, color: p.textTertiary),
              ),
          ],
        ),
        if (!_controller.thinkingEnabled)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '深度思考已关闭，只能看到生成内容；在右上角 AI 设置里打开「深度思考」才能看到思考过程。',
              style: TextStyle(fontSize: 10.5, height: 1.5, color: p.warning),
            ),
          ),
        if (msg.thinking.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          _CollapsiblePanel(
            label: '思考过程 · ${msg.thinking.characters.length} 字',
            icon: Icons.psychology_outlined,
            text: msg.thinking,
            background: p.surfaceMuted,
            // 生成中默认展开，实时看到思考；箭头可以随时收起。
            defaultExpanded: true,
            stickToBottom: true,
          ),
        ],
        if (preview.isNotEmpty) ...[
          const SizedBox(height: 6),
          _CollapsiblePanel(
            label: msg.raw.contains('@@PLAN') ? '重构方案草稿' : '生成内容草稿',
            icon: Icons.lightbulb_outline,
            text: preview,
            background: p.surface,
            defaultExpanded: true,
            stickToBottom: true,
          ),
        ],
      ],
    );
  }

  /// 流式过程中的可见预览：把 DSL 的 T:/S: 行转成「大事件/小事件」文本，
  /// 让用户在大事件 / 小事件生成时就能看到当前方案，而不是只有一个转圈。
  /// 模型还没输出结构化标记时，退化为展示原文末尾，保证一定有内容在动。
  String _streamPreview(String raw) {
    final events = <String>[];
    final plan = <String>[];
    var inPlan = false;
    var type = '';
    for (final line in raw.split('\n')) {
      final t = line.trim();
      if (t == '@@PLAN') {
        inPlan = true;
        continue;
      }
      if (t == '@@MAJOR') {
        inPlan = false;
        type = '大事件';
        continue;
      }
      if (t == '@@MINOR') {
        inPlan = false;
        type = '小事件';
        continue;
      }
      if (t == '@@END') continue;
      if (inPlan) {
        if (t.startsWith('P:') || t.startsWith('P：')) {
          plan.add(t.substring(2).trim());
        } else if (t.startsWith('P') && t.length > 2) {
          // 流式时偶尔只收到半行标记，先按内容展示，避免闪空
          plan.add(t.substring(1).trim());
        } else if (t.isNotEmpty) {
          plan.add(t);
        }
        continue;
      }
      if (t.startsWith('T:')) {
        events.add('$type：${t.substring(2).trim()}');
      } else if (t.startsWith('S:') && events.isNotEmpty) {
        final s = t.substring(2).trim();
        if (s.isNotEmpty) events[events.length - 1] += '\n  $s';
      }
    }
    final parts = <String>[];
    if (plan.isNotEmpty) parts.add('重构方案：\n${plan.join('\n')}');
    if (events.isNotEmpty) {
      // 只展示最近几项，避免长段生成把气泡撑爆；完整结果在结束后展示。
      final start = events.length > 4 ? events.length - 4 : 0;
      parts.add(events.sublist(start).join('\n\n'));
    }
    if (parts.isEmpty) {
      // 没有可识别的结构（模型还在铺垫 / 格式漂移）时展示原文末尾，
      // 让流式输出始终可见。
      final tail = raw.trim();
      if (tail.isEmpty) return '';
      return tail.length > 400 ? '…${tail.substring(tail.length - 400)}' : tail;
    }
    return parts.join('\n\n');
  }

  Widget _buildPlanCard(String plan) {
    final p = context.palette;
    // 生成完成后默认收起，点箭头展开全文；生成中由 _buildStreaming 负责展开。
    return _CollapsiblePanel(
      label: '重构方案',
      icon: Icons.lightbulb_outline,
      text: plan,
      background: p.accentSoft,
      accent: p.accent,
      defaultExpanded: false,
      selectable: true,
    );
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
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Align(
        alignment: Alignment.centerRight,
        child: OutlinedButton.icon(
          onPressed: _controller.canStart ? _start : null,
          icon: const Icon(Icons.auto_awesome, size: 15),
          label: Text(_controller.chatting ? '生成中…' : '开始重构'),
          style: OutlinedButton.styleFrom(
            foregroundColor: p.accent,
            side: BorderSide(color: p.borderStrong),
            minimumSize: Size.zero,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            visualDensity: VisualDensity.compact,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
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
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: widget.busy ? null : _submit,
            icon: const Icon(Icons.arrow_forward_rounded, size: 15),
            label: const Text('确认并生成小事件'),
            style: FilledButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 注入数量输入：中间的方框可以直接用键盘打字，两侧的 +/- 保留快速微调。
/// 输入会被限制为纯数字，提交（失焦 / 回车）时钳到 `0..max`。
class _InjectCountInput extends StatefulWidget {
  final String label;
  final int value;
  final int max;
  final ValueChanged<int> onChanged;

  const _InjectCountInput({
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
  });

  @override
  State<_InjectCountInput> createState() => _InjectCountInputState();
}

class _InjectCountInputState extends State<_InjectCountInput> {
  late final TextEditingController _ctrl;
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: '${widget.value}');
    _focus.addListener(() {
      if (!_focus.hasFocus) _commitText();
    });
  }

  @override
  void didUpdateWidget(covariant _InjectCountInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value && !_focus.hasFocus) {
      _setText(widget.value);
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _setText(int value) {
    final text = '$value';
    if (_ctrl.text == text) return;
    _ctrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// 回车 / 失焦时把输入框内容收敛到合法值；空或非法则回到当前值。
  void _commitText() {
    final parsed = int.tryParse(_ctrl.text.trim());
    if (parsed == null) {
      _setText(widget.value);
      return;
    }
    final next = parsed.clamp(0, widget.max);
    _setText(next);
    if (next != widget.value) widget.onChanged(next);
  }

  void _onChanged(String text) {
    final parsed = int.tryParse(text.trim());
    if (parsed == null) return;
    // 边打字边生效，但超出上限时先不在输入框里回写，等提交时再钳，
    // 免得刚输入的数字被直接改掉。
    if (parsed > widget.max) return;
    if (parsed != widget.value) widget.onChanged(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = widget.max > 0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 10.5,
            color: enabled ? p.textSecondary : p.textTertiary,
          ),
        ),
        const SizedBox(width: 3),
        SizedBox(
          width: 34,
          height: 24,
          child: TextField(
            controller: _ctrl,
            focusNode: _focus,
            enabled: enabled,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            textAlignVertical: TextAlignVertical.center,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            style: TextStyle(
              fontSize: 11,
              color: enabled ? p.textPrimary : p.textTertiary,
            ),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: p.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 4,
                vertical: 6,
              ),
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(5),
                borderSide: BorderSide(color: p.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(5),
                borderSide: BorderSide(color: p.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(5),
                borderSide: BorderSide(color: p.accent),
              ),
            ),
            onChanged: _onChanged,
            onSubmitted: (_) => _commitText(),
            onTapOutside: (_) {
              _focus.unfocus();
            },
          ),
        ),
        Text(
          '/${widget.max}',
          style: TextStyle(fontSize: 10.5, color: p.textTertiary),
        ),
        const SizedBox(width: 1),
        _stepButton(
          icon: Icons.remove,
          enabled: widget.value > 0,
          onTap: () {
            final next = widget.value - 1;
            _setText(next);
            widget.onChanged(next);
          },
        ),
        _stepButton(
          icon: Icons.add,
          enabled: widget.value < widget.max,
          onTap: () {
            final next = widget.value + 1;
            _setText(next);
            widget.onChanged(next);
          },
        ),
      ],
    );
  }

  Widget _stepButton({
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final p = context.palette;
    return InkResponse(
      onTap: enabled ? onTap : null,
      radius: 12,
      child: Icon(
        icon,
        size: 14,
        color: enabled ? p.textSecondary : p.textTertiary,
      ),
    );
  }
}

/// 可折叠面板：思考过程和重构方案共用。
/// 头部带箭头，点一下展开 / 收起；生成中默认展开（并滚到底），
/// 生成完成后由调用方传 `defaultExpanded: false` 收起成几行预览。
class _CollapsiblePanel extends StatefulWidget {
  final String label;
  final IconData icon;
  final String text;
  final Color background;
  final Color? accent;
  final bool defaultExpanded;

  /// 展开时是否限制高度并自动滚到底部（流式时用）。
  final bool stickToBottom;

  /// 完成后正文可选中复制。
  final bool selectable;

  const _CollapsiblePanel({
    required this.label,
    required this.icon,
    required this.text,
    required this.background,
    this.accent,
    this.defaultExpanded = false,
    this.stickToBottom = false,
    this.selectable = false,
  });

  @override
  State<_CollapsiblePanel> createState() => _CollapsiblePanelState();
}

class _CollapsiblePanelState extends State<_CollapsiblePanel> {
  late bool _expanded = widget.defaultExpanded;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = widget.accent ?? p.textTertiary;
    final style = TextStyle(fontSize: 11, height: 1.5, color: p.textSecondary);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(8, 3, 8, 6),
      decoration: BoxDecoration(
        color: widget.background,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: p.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(widget.icon, size: 12, color: color),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: widget.accent == null
                            ? FontWeight.w400
                            : FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: p.textTertiary,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: 2),
            if (widget.stickToBottom)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: _AutoScrollText(text: widget.text, style: style),
              )
            else if (widget.selectable)
              SelectableText(widget.text, style: style)
            else
              Text(widget.text, style: style),
          ] else if (widget.text.trim().isNotEmpty) ...[
            const SizedBox(height: 1),
            Text(
              widget.text,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ],
        ],
      ),
    );
  }
}

/// 流式文本容器：内容变长时自动滚到底部，用户手动往上翻时不打扰。
class _AutoScrollText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const _AutoScrollText({required this.text, required this.style});

  @override
  State<_AutoScrollText> createState() => _AutoScrollTextState();
}

class _AutoScrollTextState extends State<_AutoScrollText> {
  final ScrollController _ctrl = ScrollController();

  @override
  void didUpdateWidget(covariant _AutoScrollText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_ctrl.hasClients) return;
      final pos = _ctrl.position;
      if (pos.pixels >= pos.maxScrollExtent - 40) {
        _ctrl.jumpTo(pos.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _ctrl,
      child: Text(widget.text, style: widget.style),
    );
  }
}
