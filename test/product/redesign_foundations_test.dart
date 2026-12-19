import 'dart:math' as math;

import 'package:fikra/core/theme/product_theme.dart';
import 'package:fikra/core/theme/redesign_tokens.dart';
import 'package:fikra/core/widgets/redesign_widgets.dart';
import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart' show loadAppFonts;

Color _composite(Color fg, Color bg) => Color.fromARGB(
  255,
  ((fg.r * fg.a + bg.r * (1 - fg.a)) * 255).round(),
  ((fg.g * fg.a + bg.g * (1 - fg.a)) * 255).round(),
  ((fg.b * fg.a + bg.b * (1 - fg.a)) * 255).round(),
);

double _wcagContrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  setUpAll(loadAppFonts);
  test('semantic theme backgrounds follow Warm Editorial Paper and Espresso Ink tokens', () {
    for (final (dark, bg, surface, text) in [
      (false, 'f7f5f0', 'ffffff', '1a1916'),
      (true, '141311', '1d1b18', 'f3f0e8'),
    ]) {
      final c = RdColors(dark);
      expect(c.bg, Color(int.parse('ff$bg', radix: 16)));
      expect(c.surface, Color(int.parse('ff$surface', radix: 16)));
      expect(c.text, Color(int.parse('ff$text', radix: 16)));
      expect(_wcagContrast(c.text, c.surface), greaterThanOrEqualTo(4.5));
      expect(_wcagContrast(c.muted, c.surface), greaterThanOrEqualTo(4.5));
      expect(_wcagContrast(c.muted, c.surface2), greaterThanOrEqualTo(4.5));
      expect(_wcagContrast(c.onLime, c.lime), greaterThanOrEqualTo(4.5));
      expect(_wcagContrast(c.purple, c.surface), greaterThanOrEqualTo(4.5));
    }
  });
  test('product theme defines an opaque bordered dialogTheme in light and dark modes', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final c = RdColors(brightness == Brightness.dark);
      final dialogTheme = buildProductTheme(brightness).dialogTheme;
      expect(dialogTheme.backgroundColor, c.surface);
      expect(dialogTheme.backgroundColor!.a, 1.0);
      expect(dialogTheme.elevation, 0);
      expect(
        dialogTheme.shape,
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: c.line),
        ),
      );
    }
  });
  test('RdColors.red meets WCAG AA contrast over bg, surface, and redSoft in light and dark modes', () {
    final light = const RdColors(false);
    expect(_wcagContrast(light.red, light.bg), greaterThanOrEqualTo(4.5));
    expect(_wcagContrast(light.red, light.surface), greaterThanOrEqualTo(4.5));
    expect(_wcagContrast(light.red, light.surface2), greaterThanOrEqualTo(4.5));
    expect(_wcagContrast(light.red, _composite(light.redSoft, light.bg)), greaterThanOrEqualTo(5.0));
    expect(_wcagContrast(light.red, _composite(light.redSoft, light.surface)), greaterThanOrEqualTo(5.0));

    final dark = const RdColors(true);
    expect(_wcagContrast(dark.red, dark.bg), greaterThanOrEqualTo(4.5));
    expect(_wcagContrast(dark.red, dark.surface), greaterThanOrEqualTo(4.5));
    expect(_wcagContrast(dark.red, _composite(dark.redSoft, dark.bg)), greaterThanOrEqualTo(4.5));
    expect(_wcagContrast(dark.red, _composite(dark.redSoft, dark.surface)), greaterThanOrEqualTo(4.5));
  });
  testWidgets('RdPage exposes header semantics on its title', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildProductTheme(Brightness.light),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const RdPage(title: 'Ideas', children: [RdText('Body')]),
        ),
      );
      await tester.pumpAndSettle();
      final titleNode = tester.getSemantics(find.text('Ideas'));
      expect(titleNode.flagsCollection.isHeader, isTrue);
    } finally {
      semantics.dispose();
    }
  });
  test('content follows its first strong direction and interpolated names are isolated', () {
    expect(rdDirection('مرحبا Inter'), TextDirection.rtl);
    expect(rdDirection('Inter مرحبا'), TextDirection.ltr);
    expect(rdDirection('', TextDirection.rtl), TextDirection.rtl);
    expect(rdIsolate('علاء'), '\u2068علاء\u2069');
  });
  for (final language in ['ar', 'en']) {
    testWidgets('shared controls remain reachable at 2x text ($language)', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var presses = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildProductTheme(Brightness.light),
          locale: Locale(language),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (c) => MediaQuery(
              data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: Column(
                  children: [
                    RdButton(c.l10n.rdSave, onPressed: () => presses++),
                    RdButton(c.l10n.rdSave, key: const ValueKey('disabled')),
                    RdChip(c.l10n.rdAll, onPressed: () => presses++),
                    RdIconButton('plus', label: c.l10n.rdAddt, onPressed: () => presses++),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final finder in [find.byType(RdButton).first, find.byType(RdChip), find.byType(RdIconButton)]) {
        final size = tester.getSize(finder);
        expect(size.height, greaterThanOrEqualTo(44));
        await tester.tap(finder);
      }
      await tester.tap(find.byKey(const ValueKey('disabled')));
      expect(presses, 3);
      expect(tester.takeException(), isNull);
    });
  }
}
