import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fikra/core/theme/redesign_tokens.dart';
import 'package:fikra/core/widgets/redesign_segments.dart';
import 'package:fikra/core/widgets/redesign_widgets.dart';
import 'package:fikra/data/settings_repository.dart';
import 'package:fikra/features/account/redesign_me_screen.dart';
import 'package:fikra/features/account/session_controller.dart';
import 'package:fikra/features/workspace/note_share.dart';
import 'package:fikra/features/workspace/product_widgets.dart';
import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/app_harness.dart' show loadAppFonts;
import 'navigation_test.dart' show boot, cleanup, tapVisible;

double _wcagContrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

class MutablePreferences implements SettingsRepository {
  AppLanguage language = AppLanguage.en;
  AppTheme theme = AppTheme.dark;
  final _languages = StreamController<AppLanguage>.broadcast(), _themes = StreamController<AppTheme>.broadcast();
  @override
  Stream<AppLanguage> watchLanguage() async* {
    yield language;
    yield* _languages.stream;
  }

  @override
  Stream<AppTheme> watchTheme() async* {
    yield theme;
    yield* _themes.stream;
  }

  @override
  Future<void> setLanguage(AppLanguage value) async {
    language = value;
    _languages.add(value);
  }

  @override
  Future<void> setTheme(AppTheme value) async {
    theme = value;
    _themes.add(value);
  }

  Future<void> dispose() async {
    await _languages.close();
    await _themes.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('Unused test preference');
}

class ExportSpy implements NoteSharing {
  bool fail = false;
  Map<String, dynamic>? exported;
  @override
  bool get available => true;
  @override
  Future<void> share(Uint8List bytes, {required String filename, required String mime}) async {
    if (fail) throw StateError('must never reach the UI');
    expect(filename, endsWith('.json'));
    expect(mime, 'application/json');
    exported = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }
}

void main() {
  setUpAll(loadAppFonts);
  for (final scale in [1.0, 2.0]) {
    testWidgets('Me edits names, switches language/theme live, exports actual notes and confirms logout $scale', (
      tester,
    ) async {
      final settings = MutablePreferences(), sharing = ExportSpy();
      final r = await boot(tester, settings: settings, sharing: sharing, scale: scale, size: const Size(360, 800));
      await r.session.login('reader@example.invalid', 'fixture-only');
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('nav-3')));
      var l = tester.element(find.byType(Scaffold).first).l10n;
      expect(find.byType(Switch), findsNothing);
      await tapVisible(tester, find.text(l.rdAddName));
      await tester.enterText(find.byType(TextField).last, '  علاء  ');
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text(l.rdSave));
      expect(r.profile.name, 'علاء');
      expect(find.text('علاء'), findsOneWidget);
      await tapVisible(tester, find.text('العربية'));
      l = tester.element(find.byType(Scaffold).first).l10n;
      expect(l.localeName, 'ar');
      expect(settings.language, AppLanguage.ar);
      await tapVisible(tester, find.text(l.rdLight));
      expect(settings.theme, AppTheme.light);
      expect(Theme.of(tester.element(find.text(l.rdTheme))).brightness, Brightness.light);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tapVisible(tester, find.text(l.rdSys));
      expect(settings.theme, AppTheme.system);
      expect(Theme.of(tester.element(find.text(l.rdTheme))).brightness, Brightness.dark);
      await tester.drag(find.byType(ListView).last, const Offset(0, 220));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text('English'));
      l = tester.element(find.byType(Scaffold).first).l10n;
      expect(l.localeName, 'en');
      expect(r.profile.name, 'علاء');
      await tester.drag(find.byType(ListView).last, const Offset(0, -320));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text(l.rdExp));
      expect(sharing.exported!['scope'], 'selected_project');
      expect(sharing.exported!['project']['id'], r.workspace.selectedProjectId);
      expect(
        (sharing.exported!['notes'] as List).map((n) => n['content']).toSet(),
        r.workspace.notes.map((n) => n.content).toSet(),
      );
      sharing.fail = true;
      await tapVisible(tester, find.text(l.rdExp));
      expect(find.textContaining('must never reach'), findsNothing);
      await tester.drag(find.byType(ListView).last, const Offset(0, -360));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text(l.rdOut));
      expect(tester.widgetList<RdButton>(find.widgetWithText(RdButton, l.rdOut)).last.danger, isTrue);
      await tapVisible(tester, find.text(l.rdCancel));
      expect(r.session.stage, SessionStage.authenticated);
      await tapVisible(tester, find.text(l.rdOut));
      await tapVisible(tester, find.text(l.rdOut).last);
      expect(r.session.stage, SessionStage.unauthenticated);
      expect(tester.takeException(), isNull);
      await cleanup(tester);
      await settings.dispose();
      tester.platformDispatcher.clearPlatformBrightnessTestValue();
    });
  }
  testWidgets('Settings uses RdPage chrome and stays synchronized with Me language options', (tester) async {
    final settings = MutablePreferences();
    final r = await boot(tester, settings: settings, size: const Size(360, 800));
    await r.session.login('reader@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('nav-3')));
    final meLanguage = tester.widget<RdSegments<AppLanguage>>(find.byType(RdSegments<AppLanguage>));
    expect(meLanguage.values.keys, [AppLanguage.system, AppLanguage.ar, AppLanguage.en]);

    GoRouter.of(tester.element(find.byKey(const ValueKey('product-navigation')))).push('/settings');
    await tester.pumpAndSettle();
    expect(find.byType(RdPage), findsOneWidget);
    expect(find.byType(ProductScaffold), findsNothing);
    expect(find.byType(DropdownButtonFormField<AppLanguage>), findsNothing);
    expect(find.byType(DropdownButtonFormField<AppTheme>), findsNothing);
    expect(find.byKey(const ValueKey('manage-product-projects')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('manage-product-projects')),
        matching: find.byWidgetPredicate((w) => w is RdIcon && w.name == 'chev'),
      ),
      findsOneWidget,
    );

    final settingsLanguage = tester.widget<RdSegments<AppLanguage>>(find.byType(RdSegments<AppLanguage>));
    expect(settingsLanguage.values.keys, meLanguage.values.keys);

    await tapVisible(
      tester,
      find.descendant(of: find.byType(RdSegments<AppLanguage>), matching: find.text('System')),
    );
    expect(settings.language, AppLanguage.system);

    GoRouter.of(tester.element(find.byType(RdPage))).pop();
    await tester.pumpAndSettle();
    final updatedMeLanguage = tester.widget<RdSegments<AppLanguage>>(find.byType(RdSegments<AppLanguage>));
    expect(updatedMeLanguage.selected, AppLanguage.system);
    expect(tester.takeException(), isNull);
    await cleanup(tester);
    await settings.dispose();
  });

  for (final mode in [AppTheme.dark, AppTheme.light]) {
    testWidgets('Me avatar foreground meets WCAG AA contrast and title has header semantics (${mode.name})', (
      tester,
    ) async {
      final settings = MutablePreferences()..theme = mode;
      final semantics = tester.ensureSemantics();
      try {
        final r = await boot(tester, settings: settings, size: const Size(360, 800));
        await r.session.login('reader@example.invalid', 'fixture-only');
        await tester.pumpAndSettle();
        await tapVisible(tester, find.byKey(const ValueKey('nav-3')));

        final meFinder = find.byType(ProductMeScreen);
        final rd = RdColors(mode == AppTheme.dark);
        final initialText = tester.widget<RdText>(
          find.descendant(of: meFinder, matching: find.byWidgetPredicate((w) => w is RdText && w.text == r.profile.initial && w.size == 20)),
        );
        expect(initialText.color, rd.onLime);
        expect(_wcagContrast(initialText.color!, rd.lime), greaterThanOrEqualTo(4.5));

        final l = tester.element(meFinder).l10n;
        final headerNode = tester.getSemantics(find.descendant(of: meFinder, matching: find.text(l.rdMe)));
        expect(headerNode.flagsCollection.isHeader, isTrue);

        await cleanup(tester);
      } finally {
        semantics.dispose();
        await settings.dispose();
      }
    });
  }
}
