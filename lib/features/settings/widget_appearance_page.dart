import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/home_widget.dart';
import '../../data/widget_appearance.dart';

/// 「桌面小组件」设置页：外观、显示内容、点开后的弹窗配色。
///
/// 这里改的每一项都是**全局**的 —— 桌面上放了三张卡片，改一次三张一起变。
/// 为什么不做「每张卡片单独设置」：范围（这张卡片显示今天 / 未来 7 天）本来就
/// 在卡片自己左上角切换，那是「内容」；颜色和字号是「这张卡片长什么样」，
/// 三张卡片颜色各不相同只会让人以为哪张出错了。
///
/// 数据落在原生偏好里（见 [WidgetAppearance] 的说明），所以：
/// * 进入页面先读一次原生当前值，而不是用本地的默认值先渲染再覆盖；
/// * 每次改动先更新预览、再防抖落盘 —— 拖动滑块时不会每一帧写一次文件；
/// * 离开页面时把还没落盘的那次改动立刻写掉，避免「调完就返回」丢失。
class WidgetAppearancePage extends StatefulWidget {
  const WidgetAppearancePage({super.key, this.bridge = const HomeWidgetBridge()});

  final HomeWidgetBridge bridge;

  @override
  State<WidgetAppearancePage> createState() => _WidgetAppearancePageState();
}

class _WidgetAppearancePageState extends State<WidgetAppearancePage> {
  WidgetAppearance? _appearance;
  bool _pinning = false;
  Timer? _saveTimer;

  /// 还没写回原生的值；dispose 时兜底写一次。
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final value = await widget.bridge.loadAppearance();
    if (!mounted) return;
    setState(() => _appearance = value);
  }

  void _update(WidgetAppearance next) {
    setState(() {
      _appearance = next.normalized();
      _dirty = true;
    });
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 220), () => unawaited(_save()));
  }

  Future<void> _save() async {
    final value = _appearance;
    if (value == null || !_dirty) return;
    _dirty = false;
    await widget.bridge.saveAppearance(value);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    // 不 await：dispose 里没法等，但写在原生偏好里本身是异步落盘的，
    // 这次调用会照常完成（WidgetsBinding 不会因为它没被 await 就取消）。
    if (_dirty) unawaited(widget.bridge.saveAppearance(_appearance!));
    super.dispose();
  }

  Future<void> _pickColor({
    required String title,
    required String autoLabel,
    required int? current,
    required List<int> presets,
    required ValueChanged<int?> onPicked,
  }) async {
    final choice = await showDialog<_ColorChoice>(
      context: context,
      builder: (context) => _ColorPickerDialog(
        title: title,
        autoLabel: autoLabel,
        initial: current,
        presets: presets,
      ),
    );
    if (choice == null) return;
    onPicked(choice.color);
  }

  /// 请系统把「今日待办」钉到桌面。
  Future<void> _addToHomeScreen() async {
    if (_pinning) return;
    setState(() => _pinning = true);
    try {
      final canPin = await widget.bridge.canPin();
      if (!mounted) return;
      if (!canPin) {
        await _showAddHint(pinRequested: false);
        return;
      }
      final requested = await widget.bridge.requestPin();
      if (!mounted) return;
      // 就算系统说「请求已受理」，也把手动步骤一并摆出来：国内不少桌面
      // （小米、华为等）这个接口返回成功却根本不弹确认框。
      await _showAddHint(pinRequested: requested);
    } finally {
      if (mounted) setState(() => _pinning = false);
    }
  }

  Future<void> _showAddHint({required bool pinRequested}) {
    final headline = pinRequested
        ? '已经请系统把「今日待办」加到桌面。\n如果刚才没有弹出确认框，'
            '就用下面的办法手动添加：\n\n'
        : '';
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加桌面小组件'),
        content: Text(
          '$headline'
          '长按桌面空白处 → 小组件 → 找到「朝暮Todo」→ '
          '把「今日待办」拖到桌面上。\n\n'
          '点左上角切换清单，每张卡片可以选不同的范围。点＋新建，点任务标题'
          '改日期或优先级，点圆圈完成。勾错了就切到「今天已完成」，再点一次对勾。',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复默认外观？'),
        content: const Text('颜色、字号、显示内容都回到出厂设置，桌面上所有卡片会立刻变回去。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (confirmed == true) _update(WidgetAppearance.defaults);
  }

  @override
  Widget build(BuildContext context) {
    final appearance = _appearance;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('桌面小组件')),
      body: SafeArea(
        child: appearance == null
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    children: [
                      _WidgetPreview(
                        appearance: appearance,
                        brightness: theme.brightness,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '预览只是示意，桌面上的卡片会按同样的设置绘制。',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 24),
                      _Section(
                        title: '卡片外观',
                        children: [
                          _ColorTile(
                            icon: Icons.palette_outlined,
                            title: '卡片底色',
                            subtitle: appearance.cardColor == null
                                ? '跟随系统深浅色（浅色白卡 / 深色墨绿卡）'
                                : _hex(appearance.cardColor!),
                            color: appearance.cardColor,
                            allowAuto: true,
                            onTap: () => _pickColor(
                              title: '卡片底色',
                              autoLabel: '跟随系统深浅',
                              current: appearance.cardColor,
                              presets: _cardPresets,
                              onPicked: (color) => _update(
                                appearance.copyWith(cardColor: color),
                              ),
                            ),
                          ),
                          _SliderTile(
                            icon: Icons.opacity_outlined,
                            title: '不透明度',
                            value: '${appearance.opacity}%',
                            subtitle: appearance.opacity >= 100
                                ? '完全不透明'
                                : '桌面壁纸会透过卡片，字仍是不透明的',
                            slider: Slider(
                              value: appearance.opacity.toDouble(),
                              min: WidgetAppearance.minOpacity.toDouble(),
                              max: 100,
                              divisions: 65,
                              label: '${appearance.opacity}%',
                              onChanged: (value) => _update(
                                appearance.copyWith(opacity: value.round()),
                              ),
                            ),
                          ),
                          _SliderTile(
                            icon: Icons.format_size_outlined,
                            title: '文字大小',
                            value: '${(appearance.fontScale * 100).round()}%',
                            subtitle: _fontLabel(appearance.fontScale),
                            slider: Slider(
                              value: appearance.fontScale,
                              min: WidgetAppearance.minFontScale,
                              max: WidgetAppearance.maxFontScale,
                              divisions: 9,
                              label:
                                  '${(appearance.fontScale * 100).round()}%',
                              onChanged: (value) => _update(
                                appearance.copyWith(fontScale: value),
                              ),
                            ),
                          ),
                          _ColorTile(
                            icon: Icons.colorize_outlined,
                            title: '强调色',
                            subtitle: appearance.accent == null
                                ? '品牌绿（深色下一档更亮）'
                                : _hex(appearance.accent!),
                            color: appearance.accent,
                            allowAuto: true,
                            onTap: () => _pickColor(
                              title: '强调色',
                              autoLabel: '品牌绿',
                              current: appearance.accent,
                              presets: _accentPresets,
                              onPicked: (color) => _update(
                                appearance.copyWith(accent: color),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      _Section(
                        title: '显示哪些内容',
                        children: [
                          SwitchListTile(
                            secondary: const Icon(Icons.label_outline),
                            title: const Text('清单名'),
                            subtitle: const Text('左上角的「今天 ▾」，点它可以切换清单'),
                            value: appearance.showTitle,
                            onChanged: (value) => _update(
                              appearance.copyWith(showTitle: value),
                            ),
                          ),
                          SwitchListTile(
                            secondary: const Icon(Icons.swap_vert),
                            title: const Text('排序按钮'),
                            subtitle: const Text('点一下换一种排序，和 App 列表同步'),
                            value: appearance.showSort,
                            onChanged: (value) => _update(
                              appearance.copyWith(showSort: value),
                            ),
                          ),
                          SwitchListTile(
                            secondary: const Icon(Icons.event_note_outlined),
                            title: const Text('日期与条数'),
                            subtitle: const Text('「3 条 · 12月15日 周一」那一行'),
                            value: appearance.showCount,
                            onChanged: (value) => _update(
                              appearance.copyWith(showCount: value),
                            ),
                          ),
                          SwitchListTile(
                            secondary: const Icon(Icons.add_circle_outline),
                            title: const Text('新建按钮'),
                            subtitle: const Text('右上角的＋，点它可以不打开 App 直接记一条'),
                            value: appearance.showAdd,
                            onChanged: (value) => _update(
                              appearance.copyWith(showAdd: value),
                            ),
                          ),
                          SwitchListTile(
                            secondary: const Icon(Icons.settings_outlined),
                            title: const Text('设置按钮'),
                            subtitle: const Text(
                              '卡片右上角的齿轮，点它在桌面上直接弹出外观面板，不用打开 App',
                            ),
                            value: appearance.showSettings,
                            onChanged: (value) => _update(
                              appearance.copyWith(showSettings: value),
                            ),
                          ),
                          SwitchListTile(
                            secondary: const Icon(Icons.sell_outlined),
                            title: const Text('行尾日期标签'),
                            subtitle: const Text('每条待办右边的「逾期 / 今天 / 12/20」'),
                            value: appearance.showTag,
                            onChanged: (value) => _update(
                              appearance.copyWith(showTag: value),
                            ),
                          ),
                          SwitchListTile(
                            secondary: const Icon(Icons.chat_bubble_outline),
                            title: const Text('空清单提示'),
                            subtitle: const Text('没有待办时中间那句「今天的待办都清空了」'),
                            value: appearance.showMessage,
                            onChanged: (value) => _update(
                              appearance.copyWith(showMessage: value),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      _Section(
                        title: '点开后',
                        children: [
                          SwitchListTile(
                            secondary: const Icon(Icons.tune),
                            title: const Text('弹窗跟随卡片配色'),
                            subtitle: const Text(
                              '在桌面上点任务 / 点＋时出现的改期、选清单弹窗，'
                              '用和卡片一样的底色与强调色',
                            ),
                            value: appearance.popupFollow,
                            onChanged: (value) => _update(
                              appearance.copyWith(popupFollow: value),
                            ),
                          ),
                          if (!appearance.popupFollow) ...[
                            _ColorTile(
                              icon: Icons.crop_square,
                              title: '弹窗底色',
                              subtitle: appearance.popupBg == null
                                  ? '跟随系统深浅色'
                                  : _hex(appearance.popupBg!),
                              color: appearance.popupBg,
                              allowAuto: true,
                              onTap: () => _pickColor(
                                title: '弹窗底色',
                                autoLabel: '跟随系统深浅',
                                current: appearance.popupBg,
                                presets: _cardPresets,
                                onPicked: (color) => _update(
                                  appearance.copyWith(popupBg: color),
                                ),
                              ),
                            ),
                            _ColorTile(
                              icon: Icons.invert_colors,
                              title: '弹窗强调色',
                              subtitle: appearance.popupAccent == null
                                  ? '跟随卡片强调色'
                                  : _hex(appearance.popupAccent!),
                              color: appearance.popupAccent,
                              allowAuto: true,
                              onTap: () => _pickColor(
                                title: '弹窗强调色',
                                autoLabel: '跟随卡片强调色',
                                current: appearance.popupAccent,
                                presets: _accentPresets,
                                onPicked: (color) => _update(
                                  appearance.copyWith(popupAccent: color),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 24),
                      _Section(
                        title: '桌面',
                        children: [
                          ListTile(
                            leading: const Icon(Icons.add_to_home_screen_outlined),
                            title: const Text('添加到桌面'),
                            subtitle: const Text('请系统把「今日待办」钉到桌面，或按提示长按桌面添加'),
                            trailing: _pinning
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.chevron_right),
                            onTap: _pinning ? null : _addToHomeScreen,
                          ),
                          ListTile(
                            leading: const Icon(Icons.restart_alt),
                            title: const Text('恢复默认外观'),
                            subtitle: const Text('颜色、字号、显示内容全部回到出厂设置'),
                            enabled: !appearance.isDefault,
                            onTap: appearance.isDefault ? null : _reset,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  static String _hex(int value) {
    final argb = value.toRadixString(16).padLeft(8, '0').toUpperCase();
    // 卡片色一律不透明（透明度单独调），显示成 #RRGGBB 更好认。
    return '#${argb.substring(2)}';
  }

  static String _fontLabel(double scale) {
    if (scale <= 0.92) return '小';
    if (scale < 1.08) return '和 App 列表一致';
    if (scale < 1.2) return '大';
    return '很大，卡片一行能看到的待办会变少';
  }
}

/// 卡片底色 / 强调色的候选。前一半是「当卡片底色不刺眼」的低饱和色，
/// 深色那几档在深色模式下也能直接用。
const List<int> _cardPresets = <int>[
  0xFFFFFFFF,
  0xFFF5F2EC,
  0xFFEDF3F0,
  0xFFF6EEE8,
  0xFFEAF0F7,
  0xFFF3EDF6,
  0xFF1C2422,
  0xFF20242A,
  0xFF2A211C,
  0xFF1E2A33,
  0xFF2B2430,
  0xFF101010,
  0xFF2E8B75,
  0xFF3A6FB0,
  0xFF6B5BA8,
  0xFFB0563A,
  0xFF8A8F98,
  0xFFE0A03A,
];

const List<int> _accentPresets = <int>[
  0xFF2E8B75,
  0xFF5CC7A8,
  0xFF3A6FB0,
  0xFF4F86F7,
  0xFF6B5BA8,
  0xFFB0563A,
  0xFFD9534F,
  0xFFE0A03A,
  0xFF7A9A3A,
  0xFF8A8F98,
  0xFFE8E8E8,
  0xFF111111,
];

/// 设置页里的一个分组（和设置首页同一套样式：小标题 + 圆角卡片）。
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const Divider(height: 1));
      rows.add(children[i]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
          child: Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Material(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(kRadius),
          clipBehavior: Clip.antiAlias,
          child: Column(children: rows),
        ),
      ],
    );
  }
}

/// 一行「标题 + 一个色块/当前值」，点开调色板。
class _ColorTile extends StatelessWidget {
  const _ColorTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.allowAuto,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final int? color;
  final bool allowAuto;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (color == null)
            Text(
              allowAuto ? '自动' : '默认',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          else
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: Color(color!),
                shape: BoxShape.circle,
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
            ),
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// 一行滑块：标题、当前值在右，滑块独占一行（拖起来不挤）。
class _SliderTile extends StatelessWidget {
  const _SliderTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.subtitle,
    required this.slider,
  });

  final IconData icon;
  final String title;
  final String value;
  final String subtitle;
  final Widget slider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 22, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 16),
              Expanded(child: Text(title, style: theme.textTheme.bodyLarge)),
              Text(
                value,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 38),
            child: Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          slider,
        ],
      ),
    );
  }
}

/// 设置页顶部的卡片预览。
///
/// 底色是「模拟壁纸」的渐变，卡片按不透明度压在上面 —— 不然「60% 透明度」
/// 在白色 App 背景上看起来和 100% 一模一样，用户会以为滑块没反应。
class _WidgetPreview extends StatelessWidget {
  const _WidgetPreview({required this.appearance, required this.brightness});

  final WidgetAppearance appearance;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final palette = appearance.paletteFor(brightness);
    final scale = appearance.fontScale;
    final headerVisible = appearance.showTitle ||
        appearance.showSort ||
        appearance.showCount ||
        appearance.showAdd ||
        appearance.showSettings;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: brightness == Brightness.dark
              ? const [Color(0xFF2B3A44), Color(0xFF3D3040)]
              : const [Color(0xFFBFD4CE), Color(0xFFD9CCC1)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 真实卡片最小 250dp 宽，这里按同一比例缩放，字号看起来才接近桌面。
          final k = (constraints.maxWidth / 250).clamp(0.6, 1.8);
          final radius = 20 * k;
          return AspectRatio(
            aspectRatio: 250 / 110,
            child: Stack(
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.card
                          .withValues(alpha: appearance.opacity / 100),
                      borderRadius: BorderRadius.circular(radius),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(8 * k, 2 * k, 6 * k, 2 * k),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (headerVisible)
                          SizedBox(
                            height: 40 * k,
                            child: Row(
                              children: [
                                if (appearance.showTitle) ...[
                                  Text(
                                    '今天 ▾',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: kAppFontFamily,
                                      fontSize: 15 * k * scale,
                                      fontWeight: FontWeight.w500,
                                      color: palette.title,
                                    ),
                                  ),
                                  SizedBox(width: 3 * k),
                                ],
                                if (appearance.showSort)
                                  Container(
                                    height: 30 * k,
                                    padding: EdgeInsets.symmetric(horizontal: 6 * k),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: palette.accent
                                          .withValues(alpha: palette.chipAlpha),
                                      borderRadius: BorderRadius.circular(7 * k),
                                    ),
                                    child: Text(
                                      '时间',
                                      style: TextStyle(
                                        fontFamily: kAppFontFamily,
                                        fontSize: 11 * k * scale,
                                        color: palette.accent,
                                      ),
                                    ),
                                  ),
                                if (appearance.showCount)
                                  Expanded(
                                    child: Text(
                                      '3 条 · 12月15日 周一',
                                      maxLines: 1,
                                      textAlign: TextAlign.right,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: kAppFontFamily,
                                        fontSize: 11 * k * scale,
                                        color: palette.muted,
                                      ),
                                    ),
                                  )
                                else
                                  const Spacer(),
                                if (appearance.showSettings)
                                  Padding(
                                    padding: EdgeInsets.only(left: 4 * k),
                                    child: Icon(
                                      Icons.settings_outlined,
                                      size: 18 * k,
                                      color: palette.muted,
                                    ),
                                  ),
                                if (appearance.showAdd)
                                  Padding(
                                    padding: EdgeInsets.only(left: 6 * k),
                                    child: Icon(
                                      Icons.add,
                                      size: 22 * k,
                                      color: palette.accent,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        Expanded(
                          // 真实卡片放不下的行会被 ListView 裁掉（可以滑动），预览也照这个来：
                          // OverflowBox 让内容按自然高度排、ClipRect 裁到卡片边界，
                          // 而不是让 Column 报 overflow。
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.topCenter,
                              maxHeight: double.infinity,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _PreviewRow(
                                    k: k,
                                    scale: scale,
                                    palette: palette,
                                    title: '把周报发出去',
                                    tag: appearance.showTag ? '今天' : null,
                                    ring: priorityColor(2),
                                  ),
                                  _PreviewRow(
                                    k: k,
                                    scale: scale,
                                    palette: palette,
                                    title: '买牛奶',
                                    tag: appearance.showTag ? '逾期' : null,
                                    ring: priorityColor(1),
                                    overdue: true,
                                  ),
                                  _PreviewRow(
                                    k: k,
                                    scale: scale,
                                    palette: palette,
                                    title: '读 20 页书',
                                    tag: appearance.showTag ? '12/20' : null,
                                    ring: priorityColor(0),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({
    required this.k,
    required this.scale,
    required this.palette,
    required this.title,
    required this.tag,
    required this.ring,
    this.overdue = false,
  });

  final double k;
  final double scale;
  final WidgetPalette palette;
  final String title;
  final String? tag;
  final Color ring;
  final bool overdue;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 33 * k * (scale > 1 ? scale : 1),
      child: Row(
        children: [
          SizedBox(
            width: 33 * k,
            height: 33 * k,
            child: Center(
              child: Container(
                width: 16 * k,
                height: 16 * k,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: ring, width: 1.6 * k),
                ),
              ),
            ),
          ),
          SizedBox(width: 2 * k),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: kAppFontFamily,
                fontSize: 13.5 * k * scale,
                color: palette.text,
              ),
            ),
          ),
          if (tag != null) ...[
            SizedBox(width: 6 * k),
            Text(
              tag!,
              style: TextStyle(
                fontFamily: kAppFontFamily,
                fontSize: 11 * k * scale,
                color: overdue ? palette.overdue : palette.muted,
              ),
            ),
            SizedBox(width: 8 * k),
          ],
        ],
      ),
    );
  }
}

/// 调色板返回的东西：`_ColorChoice(null)` 表示「跟随系统 / 默认」。
class _ColorChoice {
  const _ColorChoice(this.color);

  static const _ColorChoice auto = _ColorChoice(null);

  final int? color;
}

/// 调色板：预设色板 + 自选（饱和度/明度面板 + 色相条 + 色值输入）。
///
/// 为什么不用第三方取色器：只需要一张「挑一个颜色」的对话框，多背一个包不值当；
/// 而且预设色要按卡片的实际观感挑（低饱和、深底浅底都有），通用取色器给不了。
class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({
    required this.title,
    required this.autoLabel,
    required this.initial,
    required this.presets,
  });

  final String title;

  /// 「不指定颜色」那一档的文案：卡片底色叫「跟随系统深浅」、强调色叫
  /// 「品牌绿」—— 同一个「自动」，指的不是同一件事。
  final String autoLabel;
  final int? initial;
  final List<int> presets;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late HSVColor _hsv;
  late final TextEditingController _hex;

  /// 当前颜色是不是直接点的「常用颜色」里那一格。
  ///
  /// 不能拿 `_current.toARGB32() == preset` 判断：HSVColor 来回换算有浮点误差，
  /// 点完预设再比较会差 1 个数，格子看起来「没选中」—— 用户会以为点击没生效。
  int? _preset;

  /// 是否停在「自动」那一档（跟随系统深浅 / 品牌绿）。
  ///
  /// 原来「自动」是底部三个按钮之一，和取消、确定挤在窄弹窗里会折成三行；
  /// 现在并进色板第一格，确定时才据此决定返回 null（自动）还是具体颜色。
  late bool _auto;

  @override
  void initState() {
    super.initState();
    _auto = widget.initial == null;
    _hsv = HSVColor.fromColor(
      Color(widget.initial ?? 0xFF2E8B75),
    );
    _preset = widget.presets.contains(widget.initial) ? widget.initial : null;
    _hex = TextEditingController(text: _hexOf(_current));
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  Color get _current => Color(_hsv.toColor().toARGB32());

  /// 选中一个颜色。
  ///
  /// [preset] 只有从「常用颜色」里点的时候才传；拖动面板或改色值时它必须清空，
  /// 否则格子会一直亮着一个已经不是当前色的选项。
  void _select(Color color, {bool syncHex = true, int? preset}) {
    final next = HSVColor.fromColor(color);
    setState(() {
      // 纯黑 / 纯白 / 灰的饱和度为 0，HSVColor.fromColor 给的 hue 是 0；
      // 直接用会让色相条突然跳回红色，看起来像点错了地方。
      _hsv = next.saturation == 0
          ? _hsv.withSaturation(0).withValue(next.value)
          : next;
      _preset = preset;
      _auto = false;
    });
    if (syncHex) _hex.text = _hexOf(_current);
  }

  static String _hexOf(Color color) {
    final argb = color.toARGB32().toRadixString(16).padLeft(8, '0');
    return '#${argb.substring(2).toUpperCase()}';
  }

  void _applyHex(String raw) {
    final text = raw.replaceAll('#', '').trim();
    if (text.length != 6) return;
    final value = int.tryParse(text, radix: 16);
    if (value == null) return;
    _select(Color(0xFF000000 | value), syncHex: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
      title: Text(widget.title),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 一行把「当前色」说清楚：原色 → 新色 + 色值。
            // 色值只在这里显示一次（原来输入框里还重复一遍），点它也能直接改。
            Row(
              children: [
                if (widget.initial != null) ...[
                  _Swatch(color: Color(widget.initial!), size: 30),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Icon(
                      Icons.arrow_forward,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                _Swatch(color: _current, size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _hexOf(_current),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _SaturationValueField(
              color: _hsv,
              onChanged: (value) {
                // 拖动时只更新色块和色值，不重建输入框（否则光标会跳）。
                setState(() {
                  _hsv = value;
                  _preset = null;
                  _auto = false;
                });
                _hex.text = _hexOf(_current);
              },
            ),
            const SizedBox(height: 12),
            _HueSlider(
              hue: _hsv.hue,
              onChanged: (hue) {
                _select(_hsv.withHue(hue).toColor());
              },
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _hex,
              decoration: const InputDecoration(
                labelText: '色值',
                hintText: '#2E8B75',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              maxLength: 7,
              buildCounter: (
                BuildContext context, {
                required int currentLength,
                required bool isFocused,
                required int? maxLength,
              }) =>
                  null,
              onChanged: _applyHex,
            ),
            const SizedBox(height: 16),
            Text(
              '常用颜色',
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            // 色板：自动档并入第一格（原来占了底部一个按钮），
            // 之后是预设色。每格 34dp 视觉、热区放大，颜色全在一屏内，
            // 不再因为弹窗被顶高而只露出半排。
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _AutoSwatch(
                  label: widget.autoLabel,
                  selected: _auto,
                  onTap: () => setState(() => _auto = true),
                ),
                for (final value in widget.presets)
                  GestureDetector(
                    key: ValueKey<String>('widget-color-$value'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _select(Color(value), preset: value),
                    child: SizedBox(
                      // 视觉 28dp 的圆，热区 36dp：手指偏一点也点得到。
                      width: 36,
                      height: 36,
                      child: Center(
                        child: _Swatch(
                          color: Color(value),
                          size: 28,
                          selected: !_auto && _preset == value,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      // 底部只留取消 / 确定：原来三颗按钮在窄弹窗里折成三行，很挤。
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
                _auto
                    ? _ColorChoice.auto
                    : _ColorChoice(_current.toARGB32()),
              ),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

/// 色板里的「自动」档：跟随系统深浅 / 品牌绿。
///
/// 原来它是底部第三颗按钮，和取消、确定挤在 320dp 的弹窗里会折成三行，
/// 中文长的「跟随系统深浅」还会被截断。移进色板第一格后，选中态和别的
/// 预设色一致（描边 + 浅光晕），底部就只剩两颗按钮。
class _AutoSwatch extends StatelessWidget {
  const _AutoSwatch({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.12)
              : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.size, this.selected = false});

  final Color color;
  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 2.5 : 1,
        ),
        // 深色块上品牌绿描边不够明显，加一圈同色光晕让「选中」一眼可见。
        boxShadow: selected
            ? [
                BoxShadow(
                  color: scheme.primary.withValues(alpha: 0.35),
                  blurRadius: 6,
                  spreadRadius: 1.5,
                ),
              ]
            : null,
      ),
    );
  }
}

/// 独占一块面板的触摸：按下即生效，拖动时页面不跟着上下滚。
///
/// 调色面板原来用 `GestureDetector(onPanDown/onPanUpdate)`，外面套着
/// `SingleChildScrollView`：单击时 pan 手势还没赢下竞技场，回调根本不触发，
/// 竖直拖动又会被滚动抢走 —— 表现就是「点了没反应 / 拖着拖着页面动了」。
/// `EagerGestureRecognizer` 一拿到指针就立刻获胜（剩下由 [Listener] 按原始
/// 指针事件处理），面板里怎么滑都只改颜色，滚动手势留给面板外面。
class _ColorPanelSurface extends StatelessWidget {
  const _ColorPanelSurface({required this.onChanged, required this.child});

  final ValueChanged<Offset> onChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        EagerGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
          () => EagerGestureRecognizer(),
          (EagerGestureRecognizer instance) {},
        ),
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) => onChanged(event.localPosition),
        onPointerMove: (event) => onChanged(event.localPosition),
        child: child,
      ),
    );
  }
}

/// 饱和度（横）× 明度（纵）面板。
class _SaturationValueField extends StatelessWidget {
  const _SaturationValueField({required this.color, required this.onChanged});

  final HSVColor color;
  final ValueChanged<HSVColor> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        void handle(Offset local) {
          final saturation =
              (local.dx / constraints.maxWidth).clamp(0.0, 1.0);
          final value = 1 - (local.dy / constraints.maxHeight).clamp(0.0, 1.0);
          onChanged(color.withSaturation(saturation).withValue(value));
        }

        return _ColorPanelSurface(
          onChanged: handle,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              height: 140,
              width: double.infinity,
              child: CustomPaint(painter: _SvPainter(color)),
            ),
          ),
        );
      },
    );
  }
}

class _SvPainter extends CustomPainter {
  _SvPainter(this.color);

  final HSVColor color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hue = HSVColor.fromAHSV(1, color.hue, 1, 1).toColor();
    canvas.drawRect(rect, Paint()..color = hue);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          colors: [Colors.white, Colors.transparent],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );
    final point = Offset(
      color.saturation * size.width,
      (1 - color.value) * size.height,
    );
    canvas.drawCircle(
      point,
      8,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawCircle(
      point,
      8,
      Paint()
        ..color = Colors.black26
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5,
    );
  }

  @override
  bool shouldRepaint(covariant _SvPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 色相条。
class _HueSlider extends StatelessWidget {
  const _HueSlider({required this.hue, required this.onChanged});

  final double hue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    const steps = [0, 60, 120, 180, 240, 300, 360];
    return LayoutBuilder(
      builder: (context, constraints) {
        void handle(Offset local) {
          onChanged(((local.dx / constraints.maxWidth).clamp(0.0, 1.0)) * 360);
        }

        return _ColorPanelSurface(
          onChanged: handle,
          child: Container(
            height: 26,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              gradient: LinearGradient(
                colors: [
                  for (final step in steps)
                    HSVColor.fromAHSV(1, step.toDouble() % 360, 1, 1).toColor(),
                ],
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: (hue / 360) * constraints.maxWidth - 8,
                  top: 2,
                  child: Container(
                    width: 16,
                    height: 22,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.black26),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
