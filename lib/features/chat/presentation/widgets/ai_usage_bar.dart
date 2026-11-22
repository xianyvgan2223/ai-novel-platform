import 'package:flutter/material.dart';

import 'package:deepseekapp/core/theme/app_palette.dart';
import 'package:deepseekapp/features/chat/application/ai_usage_tracker.dart';
import 'package:deepseekapp/features/chat/application/chat_context_budget.dart';

/// 各 AI 对话页共用的上下文 / 缓存条，样式与聊天页一致。
///
/// 页面只需要把控制器里的 [AiUsageTracker.snapshot] 传进来；收起状态由本
/// 组件自己保存，切换页面不会互相影响。
class AiUsageBar extends StatefulWidget {
  final AiUsageSnapshot usage;
  final bool showCacheHit;

  const AiUsageBar({super.key, required this.usage, this.showCacheHit = true});

  @override
  State<AiUsageBar> createState() => _AiUsageBarState();
}

class _AiUsageBarState extends State<AiUsageBar> {
  bool _collapsed = false;

  @override
  Widget build(BuildContext context) {
    final usage = widget.usage;
    if (usage.isEmpty) return const SizedBox.shrink();
    final p = context.palette;
    final window = usage.window > 0
        ? usage.window
        : ChatContextBudget.defaultWindow;
    final percent = window > 0
        ? (usage.tokens * 100 / window).clamp(0.0, 100.0)
        : 0.0;
    final percentText = percent > 0 && percent < 10
        ? percent.toStringAsFixed(1)
        : percent.round().toString();
    final neutralForeground = p.textSecondary;
    final neutralBackground = p.surfaceMuted;

    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: _collapsed
          ? Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
              child: Align(alignment: Alignment.centerRight, child: _toggle()),
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 1),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      _pill(
                        icon: Icons.data_usage_rounded,
                        label: '上下文',
                        value: '$percentText%',
                        foreground: neutralForeground,
                        background: neutralBackground,
                      ),
                      if (widget.showCacheHit) ...[
                        const SizedBox(width: 4),
                        _pill(
                          icon: Icons.bolt_rounded,
                          label: '缓存',
                          value: usage.cache == null ? '—' : '${usage.cache}%',
                          foreground: neutralForeground,
                          background: neutralBackground,
                        ),
                      ],
                      if (usage.compacting) ...[
                        const SizedBox(width: 4),
                        _pill(
                          leading: SizedBox(
                            width: 8,
                            height: 8,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.4,
                              color: p.textTertiary,
                            ),
                          ),
                          label: '压缩中',
                          value: '',
                          foreground: neutralForeground,
                          background: neutralBackground,
                        ),
                      ] else if (usage.compacted > 0) ...[
                        const SizedBox(width: 4),
                        _pill(
                          icon: Icons.compress,
                          label: '已压缩',
                          value: '${usage.compacted} 条',
                          foreground: neutralForeground,
                          background: neutralBackground,
                        ),
                      ],
                      const SizedBox(width: 4),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: usage.tokens > 0
                              ? Text(
                                  '${_formatTokenCount(usage.tokens)} / ${_formatTokenCount(window)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 8.5,
                                    color: p.textTertiary,
                                    height: 1.0,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                      _toggle(),
                    ],
                  ),
                  const SizedBox(height: 1),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(1),
                    child: LinearProgressIndicator(
                      value: percent / 100,
                      minHeight: 2,
                      backgroundColor: p.border,
                      color: p.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _toggle() {
    final p = context.palette;
    return Semantics(
      button: true,
      label: _collapsed ? '展开上下文与缓存' : '收起上下文与缓存',
      child: InkResponse(
        onTap: () => setState(() => _collapsed = !_collapsed),
        radius: 10,
        child: Icon(
          _collapsed
              ? Icons.keyboard_arrow_up_rounded
              : Icons.keyboard_arrow_down_rounded,
          size: 14,
          color: p.textTertiary,
        ),
      ),
    );
  }

  Widget _pill({
    IconData? icon,
    Widget? leading,
    required String label,
    required String value,
    required Color foreground,
    required Color background,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null)
            leading
          else if (icon != null)
            Icon(icon, size: 10, color: foreground),
          if (leading != null || icon != null) const SizedBox(width: 2),
          Text(
            label,
            style: TextStyle(fontSize: 9, height: 1.1, color: foreground),
          ),
          if (value.isNotEmpty) ...[
            const SizedBox(width: 2),
            Text(
              value,
              style: TextStyle(
                fontSize: 9,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: foreground,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatTokenCount(int n) {
    if (n >= 1000000) {
      return '${(n / 1000000).toStringAsFixed(1)}M';
    }
    if (n >= 1000) {
      return '${(n / 1000).toStringAsFixed(1)}K';
    }
    return '$n';
  }
}
