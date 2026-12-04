// lib/features/reader/presentation/reader_settings_page.dart
//
// 阅读设置：把阅读方式与字号从阅读页底部移到独立的设置页，
// 阅读页只保留正文和一个设置入口，界面更干净。
//
// 改动通过回调实时写回阅读页，返回时已经生效。

import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/widgets/settings_kit.dart';
import '../domain/reader_reading_settings.dart';

class ReaderSettingsPage extends StatefulWidget {
  final ReaderViewMode mode;
  final double fontSize;
  final ValueChanged<ReaderViewMode> onModeChanged;
  final ValueChanged<double> onFontSizeChanged;

  const ReaderSettingsPage({
    super.key,
    required this.mode,
    required this.fontSize,
    required this.onModeChanged,
    required this.onFontSizeChanged,
  });

  @override
  State<ReaderSettingsPage> createState() => _ReaderSettingsPageState();
}

class _ReaderSettingsPageState extends State<ReaderSettingsPage> {
  late ReaderViewMode _mode;
  late double _fontSize;

  @override
  void initState() {
    super.initState();
    _mode = widget.mode;
    _fontSize = widget.fontSize;
  }

  void _selectMode(ReaderViewMode mode) {
    if (_mode == mode) return;
    setState(() => _mode = mode);
    widget.onModeChanged(mode);
  }

  void _stepFont(double delta) {
    final next = (_fontSize + delta)
        .clamp(kReaderMinFontSize, kReaderMaxFontSize)
        .toDouble();
    if (next == _fontSize) return;
    setState(() => _fontSize = next);
    widget.onFontSizeChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(
          '阅读设置',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 18,
            color: p.textPrimary,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: p.border),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          const SettingsSectionHeader(
            icon: Icons.chrome_reader_mode_outlined,
            title: '阅读方式',
            subtitle: '滑动适合连续阅读，翻页按屏幕自动分页',
            isFirst: true,
          ),
          SettingsCard(
            children: [
              _ModeOption(
                selected: _mode == ReaderViewMode.scroll,
                icon: Icons.swap_vert_rounded,
                title: '滑动阅读',
                subtitle: '上下滑动，长文按块懒加载',
                onTap: () => _selectMode(ReaderViewMode.scroll),
              ),
              _ModeOption(
                selected: _mode == ReaderViewMode.paged,
                icon: Icons.auto_stories_outlined,
                title: '翻页阅读',
                subtitle: '左右翻页，按当前字号自动分页',
                onTap: () => _selectMode(ReaderViewMode.paged),
              ),
            ],
          ),
          const SettingsSectionHeader(
            icon: Icons.format_size_rounded,
            title: '字号',
            subtitle: '调整正文大小，返回阅读页立即生效',
          ),
          SettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '字号大小',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '当前 ${_fontSize.round()}，范围 '
                            '${kReaderMinFontSize.round()}–'
                            '${kReaderMaxFontSize.round()}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: p.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _FontStepButton(
                      icon: Icons.remove_rounded,
                      tooltip: '缩小字号',
                      enabled: _fontSize > kReaderMinFontSize,
                      onPressed: () => _stepFont(-kReaderFontStep),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${_fontSize.round()}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: p.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    _FontStepButton(
                      icon: Icons.add_rounded,
                      tooltip: '放大字号',
                      enabled: _fontSize < kReaderMaxFontSize,
                      onPressed: () => _stepFont(kReaderFontStep),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SettingsSectionHeader(
            icon: Icons.visibility_outlined,
            title: '预览',
            subtitle: '实际阅读效果',
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(kSettingsCardRadius),
              border: Border.all(color: p.border),
            ),
            child: Text(
              '阅读设置预览：春江潮水连海平，海上明月共潮生。\n'
              '调整字号与阅读方式后，阅读页会立刻使用新的设置。',
              style: TextStyle(
                fontSize: _fontSize,
                height: 1.9,
                letterSpacing: 0.2,
                color: p.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeOption extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ModeOption({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: selected ? p.accentSoft : p.surfaceMuted,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 18,
                color: selected ? p.accent : p.textSecondary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11.5, color: p.textTertiary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: selected ? p.accent : p.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _FontStepButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;

  const _FontStepButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return IconButton(
      tooltip: tooltip,
      onPressed: enabled ? onPressed : null,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: p.surfaceMuted,
        foregroundColor: p.textPrimary,
        disabledForegroundColor: p.textTertiary,
      ),
      icon: Icon(icon, size: 19),
    );
  }
}
