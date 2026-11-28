import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tokens.dart';

// -------------------------------------------------------------------------------------------
// Colour helpers (same rules as @basalt/core's color.ts, so both stacks pick the same shades).
// -------------------------------------------------------------------------------------------

double _channel(double c) => c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double luminance(Color c) => 0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

/// WCAG 2 contrast ratio between two opaque colours, 1 to 21.
double contrastRatio(Color a, Color b) {
  final la = luminance(a), lb = luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Moves a colour's lightness (keeping its hue) until it reaches [ratio] against [background].
Color ensureContrast(Color color, Color background, double ratio) {
  if (contrastRatio(color, background) >= ratio) return color;
  final hsl = HSLColor.fromColor(color);
  final darkBg = luminance(background) < 0.2;
  var best = color;
  for (var i = 1; i <= 50; i++) {
    final l = darkBg ? hsl.lightness + (1 - hsl.lightness) * i / 50 : hsl.lightness - hsl.lightness * i / 50;
    best = hsl.withLightness(l.clamp(0.0, 1.0)).toColor();
    if (contrastRatio(best, background) >= ratio) return best;
  }
  return best;
}

/// The more legible of near-black and white on top of [fill].
Color onColor(Color fill) {
  const dark = Color(0xFF0C0D10);
  return contrastRatio(fill, dark) >= contrastRatio(fill, Colors.white) ? dark : Colors.white;
}

String toHex(Color c) {
  String h(double v) => (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${h(c.r)}${h(c.g)}${h(c.b)}'.toUpperCase();
}

Color? parseHex(String input) {
  var s = input.trim().replaceFirst('#', '');
  if (RegExp(r'^[0-9a-fA-F]{3}$').hasMatch(s)) s = s.split('').map((c) => '$c$c').join();
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(s)) return null;
  return Color(0xFF000000 | int.parse(s, radix: 16));
}

/// Builds a readable dark/light pair from any colour a person picks.
BasaltAccent accentFromColor(Color c) => BasaltAccent(
      dark: ensureContrast(c, const Color(0xFF15171B), 4.5),
      light: ensureContrast(c, Colors.white, 4.5),
    );

// -------------------------------------------------------------------------------------------
// The appearance model
// -------------------------------------------------------------------------------------------

enum SurfaceTone { neutral, warm, cool, tinted, midnight }

enum FontChoice { inter, manrope, grotesk, serif, system }

enum Density { compact, comfortable, spacious }

enum Corners { sharp, soft, round }

enum NavStyle { labels, icons, floating }

enum MotionPref { system, full, reduced }

enum Depth { flat, soft, glass }

class AccentPreset {
  const AccentPreset(this.id, this.label, this.accent);
  final String id;
  final String label;
  final BasaltAccent accent;
}

const accentPresets = <AccentPreset>[
  AccentPreset('indigo', 'Indigo', BasaltAccent(dark: Color(0xFF818CF8), light: Color(0xFF4F46E5))),
  AccentPreset('blue', 'Blue', BasaltAccent(dark: Color(0xFF60A5FA), light: Color(0xFF1D4ED8))),
  AccentPreset('sky', 'Sky', BasaltAccent(dark: Color(0xFF38BDF8), light: Color(0xFF0369A1))),
  AccentPreset('teal', 'Teal', BasaltAccent(dark: Color(0xFF2DD4BF), light: Color(0xFF0F766E))),
  AccentPreset('emerald', 'Emerald', BasaltAccent(dark: Color(0xFF34D399), light: Color(0xFF047857))),
  AccentPreset('lime', 'Lime', BasaltAccent(dark: Color(0xFFA3E635), light: Color(0xFF4D7C0F))),
  AccentPreset('amber', 'Amber', BasaltAccent(dark: Color(0xFFFBBF24), light: Color(0xFFB45309))),
  AccentPreset('orange', 'Orange', BasaltAccent(dark: Color(0xFFFB923C), light: Color(0xFFC2410C))),
  AccentPreset('rose', 'Rose', BasaltAccent(dark: Color(0xFFFB7185), light: Color(0xFFBE123C))),
  AccentPreset('pink', 'Pink', BasaltAccent(dark: Color(0xFFF472B6), light: Color(0xFFBE185D))),
  AccentPreset('violet', 'Violet', BasaltAccent(dark: Color(0xFFA78BFA), light: Color(0xFF6D28D9))),
  AccentPreset('graphite', 'Graphite', BasaltAccent(dark: Color(0xFFCBD5E1), light: Color(0xFF334155))),
];

class FontOption {
  const FontOption(this.choice, this.label, this.detail, this.family);
  final FontChoice choice;
  final String label;
  final String detail;

  /// Bundled family name, or null for the phone's own font.
  final String? family;
}

const fontOptions = <FontOption>[
  FontOption(FontChoice.inter, 'Inter', 'Neutral and very readable. The default.', 'Inter'),
  FontOption(FontChoice.manrope, 'Manrope', 'Rounded and friendly, modern geometric shapes.', 'Manrope'),
  FontOption(FontChoice.grotesk, 'Space Grotesk', 'Technical character with distinctive letters.', 'SpaceGrotesk'),
  FontOption(FontChoice.serif, 'Lora', 'A calm serif for a softer, editorial feel.', 'Lora'),
  FontOption(FontChoice.system, 'System', 'Your phone’s own font.', null),
];

const textScales = <double>[0.9, 1.0, 1.1, 1.2, 1.3];

T _enum<T extends Enum>(List<T> values, Object? name, T fallback) => values.firstWhere((v) => v.name == name, orElse: () => fallback);

@immutable
class BasaltAppearance {
  const BasaltAppearance({
    this.accent = 'app',
    this.tone = SurfaceTone.neutral,
    this.font = FontChoice.inter,
    this.textScale = 1.0,
    this.boldText = false,
    this.density = Density.comfortable,
    this.corners = Corners.soft,
    this.nav = NavStyle.labels,
    this.motion = MotionPref.system,
    this.depth = Depth.soft,
  });

  /// 'app', a preset id, or '#RRGGBB'.
  final String accent;
  final SurfaceTone tone;
  final FontChoice font;
  final double textScale;
  final bool boldText;
  final Density density;
  final Corners corners;
  final NavStyle nav;
  final MotionPref motion;
  final Depth depth;

  static const defaults = BasaltAppearance();

  BasaltAppearance copyWith({
    String? accent,
    SurfaceTone? tone,
    FontChoice? font,
    double? textScale,
    bool? boldText,
    Density? density,
    Corners? corners,
    NavStyle? nav,
    MotionPref? motion,
    Depth? depth,
  }) =>
      BasaltAppearance(
        accent: accent ?? this.accent,
        tone: tone ?? this.tone,
        font: font ?? this.font,
        textScale: textScale ?? this.textScale,
        boldText: boldText ?? this.boldText,
        density: density ?? this.density,
        corners: corners ?? this.corners,
        nav: nav ?? this.nav,
        motion: motion ?? this.motion,
        depth: depth ?? this.depth,
      );

  Map<String, Object> toJson() => {
        'accent': accent,
        'tone': tone.name,
        'font': font.name,
        'textScale': textScale,
        'boldText': boldText,
        'density': density.name,
        'corners': corners.name,
        'nav': nav.name,
        'motion': motion.name,
        'depth': depth.name,
      };

  factory BasaltAppearance.fromJson(Map<String, Object?> j) => BasaltAppearance(
        accent: j['accent'] is String ? j['accent'] as String : 'app',
        tone: _enum(SurfaceTone.values, j['tone'], SurfaceTone.neutral),
        font: _enum(FontChoice.values, j['font'], FontChoice.inter),
        textScale: textScales.contains(j['textScale']) ? (j['textScale'] as num).toDouble() : 1.0,
        boldText: j['boldText'] == true,
        density: _enum(Density.values, j['density'], Density.comfortable),
        corners: _enum(Corners.values, j['corners'], Corners.soft),
        nav: _enum(NavStyle.values, j['nav'], NavStyle.labels),
        motion: _enum(MotionPref.values, j['motion'], MotionPref.system),
        depth: _enum(Depth.values, j['depth'], Depth.soft),
      );

  @override
  bool operator ==(Object other) => other is BasaltAppearance && jsonEncode(toJson()) == jsonEncode(other.toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;

  /// Resolves the accent choice; anything unknown falls back to the app's own colour.
  BasaltAccent resolveAccent(BasaltAccent app) {
    if (accent == 'app') return app;
    for (final p in accentPresets) {
      if (p.id == accent) return p.accent;
    }
    final c = parseHex(accent);
    return c == null ? app : accentFromColor(c);
  }

  String? get fontFamily => fontOptions.firstWhere((f) => f.choice == font).family;
  double get spaceScale => switch (density) { Density.compact => 0.8, Density.comfortable => 1.0, Density.spacious => 1.2 };
  double get radiusScale => switch (corners) { Corners.sharp => 0.4, Corners.soft => 1.0, Corners.round => 1.6 };
}

/// Loads and saves the appearance (per device: these apps have no accounts) and notifies listeners.
class BasaltAppearanceController extends ChangeNotifier {
  BasaltAppearanceController._(this._prefs, this._value);

  static const _key = 'basalt.appearance';
  final SharedPreferences _prefs;
  BasaltAppearance _value;

  static Future<BasaltAppearanceController> load() async {
    final prefs = await SharedPreferences.getInstance();
    var value = BasaltAppearance.defaults;
    try {
      final raw = prefs.getString(_key);
      if (raw != null) value = BasaltAppearance.fromJson(Map<String, Object?>.from(jsonDecode(raw) as Map));
    } catch (_) {
      // A damaged value falls back to the defaults rather than breaking the app.
    }
    return instance = BasaltAppearanceController._(prefs, value);
  }

  /// The controller loaded at start-up (set by [load]); the Appearance screen uses it.
  static BasaltAppearanceController? instance;

  BasaltAppearance get value => _value;

  /// The person's choice, or Android's Remove animations setting when the choice is System.
  bool get reduceMotion => switch (_value.motion) {
        MotionPref.reduced => true,
        MotionPref.full => false,
        MotionPref.system => WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations,
      };

  /// Use as `MaterialApp.builder`: applies text size, bold text and reduced motion app-wide.
  Widget wrap(BuildContext context, Widget? child) => applyMedia(context, _value, child ?? const SizedBox.shrink(), reduceMotion: reduceMotion);

  static Widget applyMedia(BuildContext context, BasaltAppearance a, Widget child, {required bool reduceMotion}) {
    final mq = MediaQuery.of(context);
    final base = mq.textScaler.scale(100) / 100;
    return MediaQuery(
      data: mq.copyWith(textScaler: TextScaler.linear(base * a.textScale), disableAnimations: mq.disableAnimations || reduceMotion),
      child: child,
    );
  }

  Future<void> set(BasaltAppearance value) async {
    _value = value;
    notifyListeners();
    await _prefs.setString(_key, jsonEncode(value.toJson()));
  }
}

/// Runtime look shared with every Basalt widget: spacing and corner scales, depth, navigation and motion.
@immutable
class BasaltLook extends ThemeExtension<BasaltLook> {
  const BasaltLook({required this.appearance, required this.reduceMotion});
  final BasaltAppearance appearance;
  final bool reduceMotion;

  double gap(double base) => (base * appearance.spaceScale).roundToDouble();
  double radius(double base) => base >= 999 ? base : (base * appearance.radiusScale).roundToDouble();
  Depth get depth => appearance.depth;
  NavStyle get nav => appearance.nav;
  Duration motion(Duration d) => reduceMotion ? Duration.zero : d;

  @override
  BasaltLook copyWith({BasaltAppearance? appearance, bool? reduceMotion}) =>
      BasaltLook(appearance: appearance ?? this.appearance, reduceMotion: reduceMotion ?? this.reduceMotion);

  @override
  BasaltLook lerp(ThemeExtension<BasaltLook>? other, double t) => other is BasaltLook && t >= 0.5 ? other : this;
}

extension BasaltLookContext on BuildContext {
  /// Spacing, corner and depth settings from Settings → Appearance (defaults outside a Basalt theme).
  BasaltLook get look =>
      Theme.of(this).extension<BasaltLook>() ?? const BasaltLook(appearance: BasaltAppearance.defaults, reduceMotion: false);
}
