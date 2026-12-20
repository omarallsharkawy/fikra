import 'dart:convert';
import 'dart:typed_data';

import 'package:fikra/app/product_runtime.dart';
import 'package:fikra/app/providers.dart';
import 'package:fikra/core/theme/product_theme.dart';
import 'package:fikra/data/product/development/development_auth.dart';
import 'package:fikra/data/product/development/development_knowledge.dart';
import 'package:fikra/data/product/local_ui_store.dart';
import 'package:fikra/features/account/redesign_me_screen.dart';
import 'package:fikra/features/workspace/local_voice_controller.dart';
import 'package:fikra/features/workspace/note_share.dart';
import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart' show loadAppFonts;
import 'navigation_test.dart' show DeviceStub, boot, cleanup, tapVisible;
import 'redesign_me_test.dart' show MutablePreferences;
import 'voice_save_lifecycle_test.dart' show VoiceSaveRepository;

class _CaptureExport implements NoteSharing {
  String? rawJson;
  @override
  bool get available => true;
  @override
  Future<void> share(Uint8List bytes, {required String filename, required String mime}) async {
    rawJson = utf8.decode(bytes);
  }
}

void main() {
  setUpAll(loadAppFonts);

  test('LocalVoiceController persists draft clips, binds to note, marks transcribed, and prunes on delete', () async {
    final store = MemoryLocalUiStore();
    final voice = LocalVoiceController(store);
    await voice.bind('acct-1');

    final clip = await voice.attachToDraft(
      projectId: 'proj-1',
      sourcePath: '/virtual/memo.m4a',
      name: 'Lecture memo',
      mimeType: 'audio/m4a',
      durationMs: 12500,
    );
    expect(clip, isNotNull);
    expect(voice.forDraft('proj-1').length, 1);
    expect(voice.forNote('note-1'), isEmpty);

    await voice.bindDraftToNote('proj-1', 'note-1');
    expect(voice.forDraft('proj-1'), isEmpty);
    expect(voice.forNote('note-1').single.name, 'Lecture memo');
    expect(voice.forNote('note-1').single.transcribed, isFalse);

    await voice.markTranscribed(clip!.id);
    expect(voice.forNote('note-1').single.transcribed, isTrue);

    // Reload from LocalUiStore to verify persistence.
    final reloaded = LocalVoiceController(store);
    await reloaded.bind('acct-1');
    expect(reloaded.forNote('note-1').single.transcribed, isTrue);
    expect(reloaded.forNote('note-1').single.durationMs, 12500);

    await reloaded.pruneNote('note-1');
    expect(reloaded.totalCount, 0);
    voice.dispose();
    reloaded.dispose();
  });

  testWidgets('Composer saves audio-only voice clip note and Note Detail transcribes it later', (tester) async {
    final r = await boot(
      tester,
      locale: const Locale('en'),
      size: const Size(360, 800),
      knowledge: VoiceSaveRepository(),
    );
    await r.session.login('other@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('nav-add')));

    await r.capture.start();
    await r.capture.stop();
    await tester.pumpAndSettle();

    // Save the clip first without transcribing immediately.
    await tapVisible(tester, find.byKey(const ValueKey('keep-recorded-voice')));
    expect(r.voice.forDraft(r.workspace.selectedProjectId).length, 1);
    expect(r.workspace.draft.content, isEmpty);

    // Save button is enabled for audio-only notes!
    await tapVisible(tester, find.byKey(const ValueKey('save-product-note')));
    final savedNote = r.workspace.notes.single;
    expect(savedNote.content, 'Voice note — open to listen or transcribe.');
    expect(r.voice.forNote(savedNote.id).length, 1);

    // Open Note Detail and transcribe the saved clip later.
    await tapVisible(tester, find.byKey(ValueKey('product-note-${savedNote.id}')));
    final l = tester.element(find.byKey(const ValueKey('note-add-audio'))).l10n;
    await tapVisible(tester, find.text(l.apiTranscribe));
    await tester.pumpAndSettle();

    expect(r.workspace.detailFor(savedNote.id)!.content, 'Reviewed voice text');
    expect(r.voice.forNote(savedNote.id).single.transcribed, isTrue);
    expect(tester.takeException(), isNull);
    await cleanup(tester);
  });

  testWidgets('Me exports and imports notes with deduplication and tag restoration', (tester) async {
    final exporter = _CaptureExport();
    final settings = MutablePreferences()
      ..language = AppLanguage.en
      ..theme = AppTheme.dark;
    final runtime = ProductRuntime(
      DevelopmentAuthRepository(),
      MemorySessionVault(),
      DevelopmentKnowledgeRepository(),
      MemoryAttemptStore(),
      DeviceStub(),
    );
    await runtime.session.login('reader@example.invalid', 'fixture-only');
    await runtime.workspace.openAccount(runtime.session.account!.id);
    final initialCount = runtime.workspace.notes.length;

    final payload = jsonEncode({
      'format': 'fikrah-notes-v1',
      'notes': [
        {
          'title': runtime.workspace.notes.first.title,
          'content': runtime.workspace.notes.first.content,
          'device_tags': ['Existing'],
        },
        {
          'title': 'Restored idea',
          'content': 'Body from backup JSON',
          'is_favorite': true,
          'device_tags': ['Backup'],
        },
      ],
    });

    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productRuntimeProvider.overrideWithValue(runtime),
          settingsRepoProvider.overrideWithValue(settings),
          noteSharingProvider.overrideWithValue(exporter),
          noteImportPickerProvider.overrideWithValue(() async => payload),
        ],
        child: MaterialApp(
          theme: buildProductTheme(Brightness.dark),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ProductMeScreen(runtime: runtime),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tapVisible(tester, find.byKey(const ValueKey('me-export-notes')));
    expect(exporter.rawJson, isNotNull);

    await tapVisible(tester, find.byKey(const ValueKey('me-import-notes')));
    await tester.pumpAndSettle();

    expect(runtime.workspace.notes.length, initialCount + 1);
    final restored = runtime.workspace.notes.firstWhere((n) => n.title == 'Restored idea');
    expect(restored.content, 'Body from backup JSON');
    expect(runtime.tags.forNote(restored.id).map((t) => t.label), contains('Backup'));
    expect(tester.takeException(), isNull);

    runtime.dispose();
    await settings.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
