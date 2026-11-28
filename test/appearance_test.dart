import 'package:basalt/basalt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const app = BasaltAccent(dark: Color(0xFFFB923C), light: Color(0xFFC2410C));

  test('every accent on every background, in both themes, is readable', () {
    final accents = [for (final p in accentPresets) p.accent, app, accentFromColor(const Color(0xFFFFFF00)), accentFromColor(const Color(0xFF0000FF)), accentFromColor(Colors.white), accentFromColor(Colors.black)];
    for (final a in accents) {
      for (final tone in SurfaceTone.values) {
        for (final b in Brightness.values) {
          final p = BasaltPalette.build(b, a, tone: tone);
          final where = '$b/$tone/${toHex(a.dark)}';
          expect(contrastRatio(p.text, p.surface), greaterThanOrEqualTo(7), reason: 'text $where');
          expect(contrastRatio(p.textMuted, p.surface), greaterThanOrEqualTo(4.5), reason: 'muted $where');
          expect(contrastRatio(p.accent, p.surface), greaterThanOrEqualTo(3), reason: 'accent $where');
          expect(contrastRatio(p.onAccent, p.accent), greaterThanOrEqualTo(4.5), reason: 'on accent $where');
        }
      }
    }
  });

  test('appearance survives a save and load, and bad values fall back', () async {
    SharedPreferences.setMockInitialValues({});
    final c = await BasaltAppearanceController.load();
    expect(c.value, BasaltAppearance.defaults);
    await c.set(const BasaltAppearance(accent: 'teal', font: FontChoice.manrope, nav: NavStyle.floating, textScale: 1.2));
    final again = await BasaltAppearanceController.load();
    expect(again.value.accent, 'teal');
    expect(again.value.font, FontChoice.manrope);
    expect(again.value.nav, NavStyle.floating);
    expect(again.value.textScale, 1.2);
    final odd = BasaltAppearance.fromJson({'tone': 'purple', 'textScale': 7, 'accent': 3});
    expect(odd, BasaltAppearance.defaults);
    expect(const BasaltAppearance(accent: '#123456').resolveAccent(app).light, isNot(app.light));
    expect(const BasaltAppearance(accent: 'mystery').resolveAccent(app), app);
  });

  testWidgets('the appearance screen previews, applies and resets', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final c = await BasaltAppearanceController.load();
    var mode = ThemeMode.system;
    await tester.pumpWidget(MaterialApp(
      theme: basaltTheme(Brightness.light, app, appearance: c.value),
      home: BasaltAppearanceScreen(appName: 'Test', appAccent: app, themeMode: mode, onThemeMode: (m) => mode = m, controller: c),
    ));
    expect(find.text('Test, your way'), findsOneWidget);
    final teal = find.bySemanticsLabel('Teal accent');
    await tester.ensureVisible(teal);
    await tester.pumpAndSettle();
    await tester.tap(teal);
    await tester.pumpAndSettle();
    expect(find.text('Apply'), findsOneWidget);
    expect(c.value.accent, 'app', reason: 'nothing changes before Apply');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(c.value.accent, 'teal');
  });

  for (final nav in NavStyle.values) {
    testWidgets('tab bar renders in the $nav style', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: basaltTheme(Brightness.dark, app, appearance: BasaltAppearance(nav: nav, depth: Depth.glass, corners: Corners.round)),
        home: BTabShell(tabs: [
          BTab(label: 'Home', icon: Icons.home_outlined, builder: (_) => const BPage(title: 'Home', children: [BCard(child: Text('Card'))])),
          BTab(label: 'Settings', icon: Icons.settings_outlined, builder: (_) => const BPage(title: 'Settings', children: [])),
        ]),
      ));
      expect(find.text('Card'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsWidgets);
    });
  }
}
