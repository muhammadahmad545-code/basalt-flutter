import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/appearance.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'widgets.dart';

/// Settings → Appearance. The screen redraws itself with the draft as you choose, and the rest of
/// the app changes only when Apply is pressed.
class BasaltAppearanceScreen extends StatefulWidget {
  const BasaltAppearanceScreen({
    super.key,
    required this.appName,
    required this.appAccent,
    required this.themeMode,
    required this.onThemeMode,
    BasaltAppearanceController? controller,
  }) : _controller = controller;

  final String appName;
  final BasaltAccent appAccent;
  final ThemeMode themeMode;

  /// Saves the theme mode where the app keeps it.
  final ValueChanged<ThemeMode> onThemeMode;
  final BasaltAppearanceController? _controller;

  @override
  State<BasaltAppearanceScreen> createState() => _BasaltAppearanceScreenState();
}

class _BasaltAppearanceScreenState extends State<BasaltAppearanceScreen> {
  BasaltAppearanceController get _c => widget._controller ?? BasaltAppearanceController.instance!;
  late ThemeMode _mode = widget.themeMode;
  late BasaltAppearance _draft = _c.value;

  bool get _dirty => _mode != widget.themeMode || _draft != _c.value;

  void _set(BasaltAppearance a) => setState(() => _draft = a);

  Future<void> _apply() async {
    await _c.set(_draft);
    widget.onThemeMode(_mode);
    if (mounted) setState(() {});
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your new appearance has not been applied yet.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
        ],
      ),
    );
    return leave ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final platform = MediaQuery.platformBrightnessOf(context);
    final brightness = switch (_mode) { ThemeMode.light => Brightness.light, ThemeMode.dark => Brightness.dark, _ => platform };
    final reduce = _draft.motion == MotionPref.reduced ||
        (_draft.motion == MotionPref.system && MediaQuery.of(context).disableAnimations);
    final theme = basaltTheme(brightness, widget.appAccent, appearance: _draft, reduceMotion: reduce);
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.of(context).pop();
      },
      child: Theme(
        data: theme,
        child: Builder(
          builder: (context) => BasaltAppearanceController.applyMedia(context, _draft, _body(context), reduceMotion: reduce),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final p = context.basalt;
    final a = _draft;
    final isDefault = _mode == ThemeMode.system && a == BasaltAppearance.defaults;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: p.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: p.bg,
        appBar: AppBar(title: const Text('Appearance')),
        bottomNavigationBar: _dirty
            ? SafeArea(
                child: Container(
                  decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.border))),
                  padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.md),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => setState(() {
                            _draft = _c.value;
                            _mode = widget.themeMode;
                          }),
                          child: const Text('Discard'),
                        ),
                      ),
                      const SizedBox(width: Gap.sm),
                      Expanded(flex: 2, child: FilledButton.icon(onPressed: _apply, icon: const Icon(Icons.check_rounded, size: 18), label: const Text('Apply'))),
                    ],
                  ),
                ),
              )
            : null,
        body: ListView(
          padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.xxl),
          children: [
            Text('Make ${widget.appName} yours. Changes show here first; Apply uses them everywhere.', style: TextStyle(color: p.textMuted)),
            const SizedBox(height: Gap.lg),
            _Preview(appName: widget.appName),
            const BSectionTitle('Theme'),
            _segments<ThemeMode>(
              [(ThemeMode.system, 'System'), (ThemeMode.light, 'Light'), (ThemeMode.dark, 'Dark')],
              _mode,
              (m) => setState(() => _mode = m),
            ),
            const BSectionTitle('Accent colour'),
            BCard(child: _accents(context)),
            const BSectionTitle('Background'),
            _tones(context),
            const BSectionTitle('Font'),
            BCard(padding: EdgeInsets.zero, child: Column(children: [for (final f in fontOptions) _fontRow(context, f)])),
            const BSectionTitle('Text size'),
            BCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final k in textScales)
                        Semantics(
                          selected: a.textScale == k,
                          button: true,
                          label: 'Text size ${(k * 100).round()} percent',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(Radii.md),
                            onTap: () => _set(a.copyWith(textScale: k)),
                            child: Container(
                              width: 52,
                              height: 64,
                              alignment: Alignment.bottomCenter,
                              padding: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(color: a.textScale == k ? p.accentSoft : null, borderRadius: BorderRadius.circular(Radii.md)),
                              child: ExcludeSemantics(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('A', textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 13 * k + (k - 0.9) * 18, fontWeight: FontWeight.w600, color: a.textScale == k ? p.accent : p.text)),
                                    Text('${(k * 100).round()}%', textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 10, color: a.textScale == k ? p.accent : p.textFaint)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: Gap.sm),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Bold text'),
                    subtitle: const Text('Every weight one step heavier, for easier reading.'),
                    value: a.boldText,
                    onChanged: (v) => _set(a.copyWith(boldText: v)),
                  ),
                ],
              ),
            ),
            const BSectionTitle('Layout and shape'),
            BCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _choice('Density', 'How much room there is around things.', [(Density.compact, 'Compact'), (Density.comfortable, 'Comfortable'), (Density.spacious, 'Spacious')], a.density, (v) => _set(a.copyWith(density: v))),
                  _choice('Corners', null, [(Corners.sharp, 'Sharp'), (Corners.soft, 'Soft'), (Corners.round, 'Round')], a.corners, (v) => _set(a.copyWith(corners: v))),
                  _choice('Depth', 'Flat uses lines only; Soft adds gentle shadows; Glass makes cards see-through.', [(Depth.flat, 'Flat'), (Depth.soft, 'Soft'), (Depth.glass, 'Glass')], a.depth, (v) => _set(a.copyWith(depth: v))),
                  _choice('Navigation bar', null, [(NavStyle.labels, 'Labels'), (NavStyle.icons, 'Icons only'), (NavStyle.floating, 'Floating')], a.nav, (v) => _set(a.copyWith(nav: v))),
                ],
              ),
            ),
            const BSectionTitle('Motion'),
            BCard(
              child: _choice(
                'Animations',
                'Reduced keeps everything still. System follows your phone’s Remove animations setting.',
                [(MotionPref.system, 'System'), (MotionPref.full, 'Full'), (MotionPref.reduced, 'Reduced')],
                a.motion,
                (v) => _set(a.copyWith(motion: v)),
              ),
            ),
            const SizedBox(height: Gap.lg),
            TextButton.icon(
              onPressed: isDefault
                  ? null
                  : () => setState(() {
                        _draft = BasaltAppearance.defaults;
                        _mode = ThemeMode.system;
                      }),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('Reset to default'),
            ),
            Text('Saved on this phone. A backup or a new phone starts with the default look.',
                textAlign: TextAlign.center, style: TextStyle(color: p.textFaint, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }

  Widget _segments<T>(List<(T, String)> options, T value, ValueChanged<T> onChanged) => SizedBox(
        width: double.infinity,
        child: SegmentedButton<T>(
          showSelectedIcon: false,
          segments: [for (final (v, l) in options) ButtonSegment<T>(value: v, label: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis))],
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      );

  Widget _choice<T>(String title, String? detail, List<(T, String)> options, T value, ValueChanged<T> onChanged) {
    final p = context.basalt;
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w500)),
          if (detail != null) Text(detail, style: TextStyle(color: p.textMuted, fontSize: 12.5)),
          const SizedBox(height: Gap.sm),
          _segments(options, value, onChanged),
        ],
      ),
    );
  }

  Widget _swatch(BuildContext context, String id, Color color, String label) {
    final p = context.basalt;
    final selected = _draft.accent == id;
    return Semantics(
      selected: selected,
      button: true,
      label: '$label accent',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => _set(_draft.copyWith(accent: id)),
        child: SizedBox(
          width: 56,
          child: ExcludeSemantics(
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: selected ? color : Colors.transparent, width: 2)),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
                    child: selected ? Icon(Icons.check_rounded, size: 18, color: onColor(color)) : null,
                  ),
                ),
                const SizedBox(height: 4),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: selected ? p.text : p.textMuted)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _accents(BuildContext context) {
    final p = context.basalt;
    final dark = p.isDark;
    final custom = parseHex(_draft.accent);
    return Wrap(
      spacing: 4,
      runSpacing: Gap.md,
      alignment: WrapAlignment.spaceBetween,
      children: [
        _swatch(context, 'app', dark ? widget.appAccent.dark : widget.appAccent.light, widget.appName),
        for (final pr in accentPresets) _swatch(context, pr.id, dark ? pr.accent.dark : pr.accent.light, pr.label),
        Semantics(
          button: true,
          selected: custom != null,
          label: 'Custom accent colour',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () async {
              final picked = await showModalBottomSheet<Color>(
                context: context,
                isScrollControlled: true,
                builder: (_) => Theme(data: Theme.of(context), child: _ColorPickerSheet(initial: custom ?? p.accent)),
              );
              if (picked != null) _set(_draft.copyWith(accent: toHex(picked)));
            },
            child: SizedBox(
              width: 56,
              child: ExcludeSemantics(
                child: Column(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: custom != null ? p.accent : Colors.transparent, width: 2)),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: custom != null ? p.accent : p.fill, border: custom != null ? null : Border.all(color: p.border)),
                        child: Icon(Icons.colorize_rounded, size: 16, color: custom != null ? p.onAccent : p.textMuted),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('Custom', style: TextStyle(fontSize: 12, color: custom != null ? p.text : p.textMuted)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _tones(BuildContext context) {
    final p = context.basalt;
    final accent = _draft.resolveAccent(widget.appAccent);
    const tones = [(SurfaceTone.neutral, 'Neutral'), (SurfaceTone.warm, 'Warm'), (SurfaceTone.cool, 'Cool'), (SurfaceTone.tinted, 'Tinted'), (SurfaceTone.midnight, 'Pure black')];
    return Row(
      children: [
        for (final (t, label) in tones)
          Expanded(
            child: Semantics(
              selected: _draft.tone == t,
              button: true,
              label: '$label background',
              child: GestureDetector(
                onTap: () => _set(_draft.copyWith(tone: t)),
                child: ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Builder(builder: (context) {
                      final pal = BasaltPalette.build(p.brightness, accent, tone: t);
                      return Column(
                        children: [
                          AspectRatio(
                            aspectRatio: 0.8,
                            child: Container(
                              padding: const EdgeInsets.all(5),
                              decoration: BoxDecoration(color: pal.bg, borderRadius: BorderRadius.circular(Radii.md), border: Border.all(color: _draft.tone == t ? p.accent : p.border, width: 2)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: Container(decoration: BoxDecoration(color: pal.surface, borderRadius: BorderRadius.circular(5), border: Border.all(color: pal.border)))),
                                  const SizedBox(height: 4),
                                  FractionallySizedBox(widthFactor: 0.6, child: Container(height: 8, decoration: BoxDecoration(color: pal.accent, borderRadius: BorderRadius.circular(4)))),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: _draft.tone == t ? p.text : p.textMuted)),
                        ],
                      );
                    }),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _fontRow(BuildContext context, FontOption f) {
    final p = context.basalt;
    final selected = _draft.font == f.choice;
    final style = TextStyle(fontFamily: f.family, package: f.family == null ? null : BasaltType.package);
    return Semantics(
      selected: selected,
      button: true,
      label: '${f.label} font',
      child: InkWell(
        onTap: () => _set(_draft.copyWith(font: f.choice)),
        child: ExcludeSemantics(
          child: Container(
            decoration: BoxDecoration(border: f == fontOptions.first ? null : Border(top: BorderSide(color: p.border))),
            padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.md),
            child: Row(
              children: [
                SizedBox(width: 44, child: Text('Aa', style: style.copyWith(fontSize: 22, fontWeight: FontWeight.w600, color: selected ? p.accent : p.text))),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(f.label, style: style.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: p.text)),
                      Text(f.detail, style: TextStyle(fontSize: 12.5, color: p.textMuted)),
                    ],
                  ),
                ),
                if (selected) Icon(Icons.check_rounded, color: p.accent) else const SizedBox(width: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A miniature screen built from the real widgets, so it shows exactly what Apply will do.
class _Preview extends StatefulWidget {
  const _Preview({required this.appName});
  final String appName;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  bool _on = true;
  int _chip = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.basalt;
    final look = context.look;
    final glass = look.depth == Depth.glass;
    return Semantics(
      label: 'Preview',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(look.radius(Radii.xl) + 4),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.bg,
            border: Border.all(color: p.border),
            gradient: glass
                ? RadialGradient(center: const Alignment(-0.7, -1.1), radius: 1.3, colors: [p.accent.withValues(alpha: p.isDark ? 0.32 : 0.22), p.bg])
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(Gap.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('PREVIEW', style: BasaltType.overline.copyWith(color: p.accent)),
                    const SizedBox(height: 4),
                    Text('${widget.appName}, your way', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: Gap.md),
                    BCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              BIconTile(Icons.auto_awesome_rounded, color: p.accent),
                              const SizedBox(width: Gap.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Smart reminders', style: Theme.of(context).textTheme.titleSmall),
                                    Text('Body text, captions and controls', style: Theme.of(context).textTheme.bodySmall),
                                  ],
                                ),
                              ),
                              Switch(value: _on, onChanged: (v) => setState(() => _on = v)),
                            ],
                          ),
                          const SizedBox(height: Gap.md),
                          Wrap(spacing: Gap.sm, children: [
                            for (final (i, l) in [(0, 'Today'), (1, 'This week'), (2, 'All')])
                              ChoiceChip(label: Text(l), selected: _chip == i, onSelected: (_) => setState(() => _chip = i)),
                          ]),
                          const SizedBox(height: Gap.md),
                          FilledButton(onPressed: () {}, child: const Text('Primary action')),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IgnorePointer(
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: true,
                  child: _MiniNav(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniNav extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = context.basalt;
    final look = context.look;
    final labels = look.nav != NavStyle.icons;
    final row = Row(
      children: [
        for (final (i, icon, label) in [(0, Icons.home_rounded, 'Home'), (1, Icons.notifications_outlined, 'Alerts'), (2, Icons.settings_outlined, 'Settings')])
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: labels ? 52 : 60,
                  height: 28,
                  decoration: BoxDecoration(color: i == 0 ? p.accentSoft : null, borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, size: 19, color: i == 0 ? p.accent : p.textFaint),
                ),
                if (labels) Text(label, style: TextStyle(fontSize: 10.5, color: i == 0 ? p.text : p.textFaint, fontWeight: i == 0 ? FontWeight.w600 : FontWeight.w500)),
              ],
            ),
          ),
      ],
    );
    if (look.nav == NavStyle.floating) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(Gap.md, 0, Gap.md, Gap.md),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: Gap.sm),
          decoration: BoxDecoration(
            color: p.surfaceRaised,
            borderRadius: BorderRadius.circular(look.radius(26)),
            border: Border.all(color: p.text.withValues(alpha: 0.06)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: p.isDark ? 0.4 : 0.12), blurRadius: 20, offset: const Offset(0, 6))],
          ),
          child: row,
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Gap.sm),
      decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.border))),
      child: row,
    );
  }
}

/// Saturation/brightness square, hue strip and a hex field, with dark and light samples.
class _ColorPickerSheet extends StatefulWidget {
  const _ColorPickerSheet({required this.initial});
  final Color initial;

  @override
  State<_ColorPickerSheet> createState() => _ColorPickerSheetState();
}

class _ColorPickerSheetState extends State<_ColorPickerSheet> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final TextEditingController _hex = TextEditingController(text: toHex(widget.initial));

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _update(HSVColor c) => setState(() {
        _hsv = c;
        _hex.text = toHex(c.toColor());
      });

  @override
  Widget build(BuildContext context) {
    final p = context.basalt;
    final color = _hsv.toColor();
    final pair = accentFromColor(color);
    final adjusted = pair.dark != color || pair.light != color;
    final pure = HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor();
    return Padding(
      padding: EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, MediaQuery.viewInsetsOf(context).bottom + Gap.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Pick your colour', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: Gap.lg),
          LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth;
            const h = 200.0;
            void at(Offset o) => _update(_hsv.withSaturation((o.dx / w).clamp(0.0, 1.0)).withValue(1 - (o.dy / h).clamp(0.0, 1.0)));
            return Semantics(
              label: 'Saturation and brightness',
              child: GestureDetector(
                onPanDown: (d) => at(d.localPosition),
                onPanUpdate: (d) => at(d.localPosition),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.lg),
                  child: SizedBox(
                    height: h,
                    child: Stack(
                      children: [
                        Positioned.fill(child: ColoredBox(color: pure)),
                        const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.white, Color(0x00FFFFFF)])))),
                        const Positioned.fill(
                          child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Colors.black]))),
                        ),
                        Positioned(
                          left: _hsv.saturation * w - 13,
                          top: (1 - _hsv.value) * h - 13,
                          child: Container(width: 26, height: 26, decoration: BoxDecoration(shape: BoxShape.circle, color: color, border: Border.all(color: Colors.white, width: 3))),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: Gap.lg),
          LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth;
            void at(Offset o) => _update(_hsv.withHue((o.dx / w).clamp(0.0, 0.9999) * 360));
            return Semantics(
              label: 'Hue',
              child: GestureDetector(
                onPanDown: (d) => at(d.localPosition),
                onPanUpdate: (d) => at(d.localPosition),
                child: SizedBox(
                  height: 28,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            gradient: const LinearGradient(colors: [Color(0xFFFF0000), Color(0xFFFFFF00), Color(0xFF00FF00), Color(0xFF00FFFF), Color(0xFF0000FF), Color(0xFFFF00FF), Color(0xFFFF0000)]),
                          ),
                        ),
                      ),
                      Positioned(
                        left: _hsv.hue / 360 * w - 14,
                        top: 0,
                        child: Container(width: 28, height: 28, decoration: BoxDecoration(shape: BoxShape.circle, color: pure, border: Border.all(color: Colors.white, width: 3))),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: Gap.lg),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _hex,
                  decoration: const InputDecoration(labelText: 'Hex'),
                  maxLength: 7,
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (v) {
                    final c = parseHex(v);
                    if (c != null && v.replaceAll('#', '').length == 6) setState(() => _hsv = HSVColor.fromColor(c));
                  },
                ),
              ),
              const SizedBox(width: Gap.md),
              _sample(const Color(0xFF15171B), pair.dark, p.border),
              const SizedBox(width: 6),
              _sample(Colors.white, pair.light, p.border),
            ],
          ),
          Text(
            adjusted
                ? 'Shown as it will look: the shade is adjusted a little in light or dark mode so text in this colour stays readable.'
                : 'Readable as it is in both light and dark mode.',
            style: TextStyle(color: p.textMuted, fontSize: 12.5),
          ),
          const SizedBox(height: Gap.lg),
          Row(
            children: [
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))),
              const SizedBox(width: Gap.sm),
              Expanded(child: FilledButton(onPressed: () => Navigator.pop(context, color), child: const Text('Use this colour'))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sample(Color bg, Color fg, Color border) => Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.md), border: Border.all(color: border)),
        child: Container(width: 22, height: 22, decoration: BoxDecoration(shape: BoxShape.circle, color: fg)),
      );
}
