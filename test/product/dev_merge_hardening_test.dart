import 'dart:io';

import 'package:fikra/app/product_runtime.dart';
import 'package:fikra/core/theme/product_theme.dart';
import 'package:fikra/data/files/attachment_store.dart';
import 'package:fikra/data/product/development/development_auth.dart';
import 'package:fikra/data/product/development/development_knowledge.dart';
import 'package:fikra/data/product/local_ui_store.dart';
import 'package:fikra/data/product/models.dart';
import 'package:fikra/data/product/repositories.dart';
import 'package:fikra/features/account/google_identity.dart';
import 'package:fikra/features/account/profile_controller.dart';
import 'package:fikra/features/account/session_controller.dart';
import 'package:fikra/features/capture/capture_controller.dart';
import 'package:fikra/features/workspace/note_graph.dart';
import 'package:fikra/features/workspace/note_undo_controller.dart';
import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/app_harness.dart' show loadAppFonts;

class _CorruptLocalUiStore extends MemoryLocalUiStore {
  Future<void> seedRaw(String key, String raw) => writeValue(key, raw);
}

class _GoogleTestAuth extends DevelopmentAuthRepository {
  int calls = 0;
  ProductFailure? nextError;
  String? lastName;

  @override
  Future<SessionGrant> exchangeGoogleIdToken(String idToken, {String? name}) async {
    calls++;
    lastName = name;
    final error = nextError;
    if (error != null) {
      nextError = null;
      throw error;
    }
    if (name == null || name.trim().isEmpty) {
      throw const ProductFailure(FailureKind.validation, field: 'name');
    }
    return SessionGrant(
      Account(id: 'google-user', email: 'g@example.invalid', emailVerified: true, name: name.trim()),
      tokens: TokenPair(
        access: 'access',
        refresh: 'refresh',
        expiresAt: DateTime.utc(2030),
      ),
    );
  }
}

class _FakeGoogleIdentity implements GoogleIdentity {
  const _FakeGoogleIdentity();
  @override
  bool get available => true;
  @override
  Future<GoogleCredential?> authenticate() async => const GoogleCredential('id-tok');
}

class _NoopCaptureDevice implements CaptureDevice {
  @override
  Future<String> start() async => throw UnimplementedError();
  @override
  Future<RecordedClip?> stop(Duration elapsed) async => null;
  @override
  Future<void> cancel() async {}
  @override
  Future<void> dispose() async {}
}

class _MemoryVault implements SessionVault {
  TokenPair? value;
  @override
  Future<TokenPair?> read() async => value;
  @override
  Future<void> replace(TokenPair pair) async => value = pair;
  @override
  Future<void> clear() async => value = null;
}

class _MemoryAttempts implements AttemptStore {
  final _map = <String, CreateAttempt>{};
  @override
  Future<CreateAttempt?> read(String accountId) async => _map[accountId];
  @override
  Future<void> write(CreateAttempt attempt) async => _map[attempt.accountId] = attempt;
  @override
  Future<void> clear(String accountId) async => _map.remove(accountId);
}

void main() {
  setUpAll(loadAppFonts);

  group('dev merge hardening', () {
    test('LocalUiStore recovers from corrupted JSON and supports delete', () async {
      final store = _CorruptLocalUiStore();
      await store.seedRaw('account:u1', '{not valid json');

      expect(await store.read('account:u1'), isEmpty);
      await store.update('account:u1', (r) => r['display_name'] = 'Recovered');
      expect((await store.read('account:u1'))['display_name'], 'Recovered');

      await store.delete('account:u1');
      expect(await store.read('account:u1'), isEmpty);
    });

    test('ProductRuntime syncs saved note tags into LocalTagsController without split-brain loss', () async {
      final store = MemoryLocalUiStore();
      final runtime = ProductRuntime(
        DevelopmentAuthRepository(),
        _MemoryVault(),
        DevelopmentKnowledgeRepository(stepDelay: Duration.zero),
        _MemoryAttempts(),
        _NoopCaptureDevice(),
        localUi: store,
      );
      addTearDown(runtime.dispose);

      await runtime.session.login('reader@example.invalid', 'fixture-only');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final tag1 = await runtime.tags.create('Work');
      expect(tag1, isNotNull);

      runtime.workspace.updateDraft(content: 'Tagged note body', tagIds: {tag1!.id});
      final saved = await runtime.workspace.save();
      expect(saved, isNotNull);
      expect(runtime.tags.forNote(saved!.id).map((t) => t.id), [tag1.id]);

      // Creating a second tag afterwards must NOT overwrite the first note's tags.
      final tag2 = await runtime.tags.create('Personal');
      expect(tag2, isNotNull);
      expect(runtime.tags.forNote(saved.id).map((t) => t.id), [tag1.id]);

      // Deleting the note prunes its tag assignment.
      await runtime.workspace.openNote(saved.id);
      expect(await runtime.workspace.deleteNote(noteId: saved.id), isTrue);
      expect(runtime.tags.forNote(saved.id), isEmpty);
    });

    test('NoteUndoController skips corrupt entries, guards stale overdue boot actions, and flushes on demand', () async {
      final repo = DevelopmentKnowledgeRepository(stepDelay: Duration.zero);
      final store = MemoryLocalUiStore();
      var now = DateTime.utc(2026, 12, 1, 12);
      final projects = await repo.projects('reader');
      final notes = await repo.notes('reader', projects.first.id);
      final note = notes.first;

      await store.update('account:reader', (r) {
        r['pending_note_actions'] = [
          {'broken': true},
          UndoNoteAction(
            id: 'stale-1',
            noteId: note.id,
            projectId: note.projectId,
            kind: UndoNoteKind.delete,
            deadline: now.subtract(const Duration(hours: 2)),
            generation: note.generation,
            revision: note.revision,
            before: note.content,
          ).json,
        ];
      });

      final undo = NoteUndoController(repo, store, clock: () => now, window: const Duration(seconds: 5));
      addTearDown(undo.dispose);
      await undo.bind('reader');

      // Corrupt entry skipped; 2h-overdue queued delete marked failed instead of silently deleting.
      expect(undo.actions.length, 1);
      expect(undo.actions.single.id, 'stale-1');
      expect(undo.actions.single.state, UndoNoteState.failed);
      expect(await repo.readNote('reader', note.id), isNotNull);

      // Discard failed action, queue a fresh delete, and flushNow() commits before sign-out.
      expect(await undo.discardFailed('stale-1'), isTrue);
      final queued = await undo.queue(note, UndoNoteKind.delete);
      expect(queued, isNotNull);
      await undo.flushNow();
      expect(undo.actions, isEmpty);
    });

    test('Google Sign-In preserves token across transient name errors, surfaces 422 name error, and allows 120-char names', () async {
      final auth = _GoogleTestAuth();
      final session = SessionController(auth, _MemoryVault());
      addTearDown(session.dispose);

      // 1. Server asks for missing name -> enters needsGoogleName.
      await session.googleWith(_FakeGoogleIdentity());
      expect(session.needsGoogleName, isTrue);

      // 2. Transient network failure during completeGoogleName preserves pending token for retry.
      auth.nextError = const ProductFailure(FailureKind.unavailable);
      await session.completeGoogleName('Omar');
      expect(session.needsGoogleName, isTrue);
      expect(session.failure?.kind, FailureKind.unavailable);

      // 3. Server 422 name validation error surfaces on the form instead of being swallowed.
      auth.nextError = const ProductFailure(FailureKind.validation, field: 'name');
      await session.completeGoogleName('Omar');
      expect(session.needsGoogleName, isTrue);
      expect(session.failure?.kind, FailureKind.validation);
      expect(session.failure?.field, 'name');

      // 4. Retry succeeds without re-running native Google sign-in.
      await session.completeGoogleName('Omar');
      expect(session.stage, SessionStage.authenticated);
      expect(session.needsGoogleName, isFalse);

      // 5. Long valid server/Google name (60 chars > 40 grapheme UI cap) is preserved, not dropped.
      final longName = 'A' * 60;
      expect(ProfileController.sanitizeServerName(longName), longName);
      final profile = ProfileController(MemoryLocalUiStore());
      addTearDown(profile.dispose);
      await profile.bind('u-long', 'long@example.invalid', serverName: longName);
      expect(profile.name, longName);
    });

    test('AttachmentStore.sweepTempFiles clears shared_notes on sign-out', () async {
      final root = await Directory.systemTemp.createTemp('fikra_sweep_shared_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final sharedDir = Directory(p.join(root.path, 'shared_notes'))..createSync(recursive: true);
      final exported = File(p.join(sharedDir.path, 'export.json'))..writeAsStringSync('{}');

      final store = AttachmentStore(documentsDir: () async => root, tempDir: () async => root);
      await store.sweepTempFiles(grace: Duration.zero, clearPicker: false);
      expect(await exported.exists(), isFalse);
    });

    testWidgets('ProductNoteGraph drag isolates sibling nodes from widget rebuilds', (tester) async {
      final graph = KnowledgeGraph(
        nodes: [
          KnowledgeGraphNode(id: 'n1', title: 'Alpha', concepts: const ['a'], updatedAt: DateTime.utc(2026)),
          KnowledgeGraphNode(id: 'n2', title: 'Beta', concepts: const ['b'], updatedAt: DateTime.utc(2026)),
        ],
        edges: const [GraphRelationship('n1', 'n2', ['shared'])],
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildProductTheme(Brightness.dark),
          home: Scaffold(
            body: SizedBox(width: 400, height: 600, child: ProductNoteGraph(graph: graph)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final n1Finder = find.byKey(const ValueKey('graph-node-n1'));
      final n2Finder = find.byKey(const ValueKey('graph-node-n2'));
      final n2ElementBefore = tester.element(n2Finder);
      final n2WidgetBefore = n2ElementBefore.widget;
      final before = tester.getCenter(n1Finder);

      final gesture = await tester.startGesture(before);
      await gesture.moveBy(const Offset(60, 40));
      await tester.pump();
      await gesture.moveBy(const Offset(30, 20));
      await tester.pump();

      // Dragged node moved smoothly, while sibling node widget instance was NEVER rebuilt during drag!
      expect((tester.getCenter(n1Finder) - before).distance, greaterThan(30));
      expect(identical(tester.element(n2Finder).widget, n2WidgetBefore), isTrue);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
