import 'dart:async';

import 'package:fikra/core/theme/product_theme.dart';
import 'package:fikra/core/widgets/redesign_search.dart';
import 'package:fikra/core/widgets/redesign_widgets.dart';
import 'package:fikra/data/product/development/development_knowledge.dart';
import 'package:fikra/data/product/models.dart';
import 'package:fikra/features/workspace/note_graph.dart';
import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart' show loadAppFonts;
import 'auth_layout_test.dart' show fill;
import 'navigation_test.dart' show boot, cleanup, tapVisible;

class _SearchAndSourceRepo extends DevelopmentKnowledgeRepository {
  _SearchAndSourceRepo() : super(stepDelay: Duration.zero);
  final stream = StreamController<ChatEvent>();
  late Conversation created;

  @override
  Future<List<NoteSearchResult>> search(String accountId, String projectId, String query) async => const [
    NoteSearchResult(noteId: 'search-hit', title: 'Filtered hit', content: 'Only hit', score: 0.9),
  ];

  @override
  Future<Conversation> createConversation(String accountId, String projectId) async =>
      created = await super.createConversation(accountId, projectId);

  @override
  Stream<ChatEvent> send(String accountId, String conversationId, String text) {
    final user = KnowledgeMessage(
      id: 'u1',
      role: 'user',
      content: text,
      supported: null,
      createdAt: DateTime(2026),
    );
    final reply = KnowledgeMessage(
      id: 'a1',
      role: 'assistant',
      content: 'Grounded answer.',
      supported: true,
      createdAt: DateTime(2026),
      sources: const [
        NoteSourceReference('n-long', 'Quarterly architecture review notes'),
        NoteSourceReference('n-short', 'Short title'),
      ],
    );
    scheduleMicrotask(() => stream.add(ChatComplete(created, user, reply)));
    return stream.stream;
  }
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('RdSearch shows 44dp clear button only when non-empty and clears on tap', (tester) async {
    var latest = '';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildProductTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: RdSearch(
              value: '',
              label: context.l10n.rdSearch,
              onChanged: (v) => latest = v,
              onSubmitted: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(Scaffold)).l10n;
    expect(find.byTooltip(l.clearSearch), findsNothing);

    await tester.enterText(find.byType(TextField), 'ideas');
    await tester.pumpAndSettle();
    expect(latest, 'ideas');
    final clearBtn = find.byTooltip(l.clearSearch);
    expect(clearBtn, findsOneWidget);
    expect(tester.getSize(clearBtn).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(clearBtn).height, greaterThanOrEqualTo(44));

    await tester.tap(clearBtn);
    await tester.pumpAndSettle();
    expect(latest, '');
    expect(find.byTooltip(l.clearSearch), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, isEmpty);
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('Home search clear button restores full notes list ($lang)', (tester) async {
      final repo = _SearchAndSourceRepo();
      addTearDown(() => unawaited(repo.stream.close()));
      final r = await boot(tester, knowledge: repo, locale: Locale(lang));
      await r.session.login('reader@example.invalid', 'fixture-only');
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(Scaffold).first).l10n;

      await fill(tester, 'search-${r.workspace.selectedProjectId}', 'filter');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Filtered hit'), findsOneWidget);
      expect(r.workspace.results, isNotNull);

      final clearBtn = find.byTooltip(l.clearSearch);
      expect(clearBtn, findsOneWidget);
      await tapVisible(tester, clearBtn);
      expect(r.workspace.query, isEmpty);
      expect(r.workspace.results, isNull);
      expect(find.text('Filtered hit'), findsNothing);
      expect(find.byKey(ValueKey('product-note-${r.workspace.notes.first.id}')), findsOneWidget);
      expect(find.byTooltip(l.clearSearch), findsNothing);
      expect(tester.takeException(), isNull);
      await cleanup(tester);
    });
  }

  testWidgets('RdChip centers interactive pill and aligns with static tag chips on ProductNoteScreen', (tester) async {
    final r = await boot(tester, locale: const Locale('en'));
    await r.session.login('reader@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    final note = r.workspace.notes.first;
    final tag = await r.tags.create('Design');
    await r.tags.assign(note.id, {tag!.id});
    await tester.pumpAndSettle();

    await tapVisible(tester, find.byKey(ValueKey('product-note-${note.id}')));

    final tagChip = find.widgetWithText(RdChip, 'Design');
    final addChip = find.byKey(const ValueKey('note-add-tag'));
    expect(tagChip, findsOneWidget);
    expect(addChip, findsOneWidget);
    expect(tester.getSize(addChip).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(addChip).width, greaterThanOrEqualTo(44));

    final tagCenterY = tester.getCenter(tagChip).dy;
    final addPill = find.descendant(of: addChip, matching: find.byType(Container)).first;
    final addPillCenterY = tester.getCenter(addPill).dy;
    expect((tagCenterY - addPillCenterY).abs(), lessThanOrEqualTo(1.0));
    expect(tester.takeException(), isNull);
    await cleanup(tester);
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('ProductNoteGraph overlay zoom and fit controls work and respect RTL ($lang)', (tester) async {
      final r = await boot(tester, locale: Locale(lang));
      await r.session.login('reader@example.invalid', 'fixture-only');
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('nav-1')));
      final l = tester.element(find.byType(Scaffold).first).l10n;

      final zoomIn = find.byKey(const ValueKey('graph-zoom-in'));
      final zoomOut = find.byKey(const ValueKey('graph-zoom-out'));
      final fit = find.byKey(const ValueKey('graph-fit'));
      final controls = find.byKey(const ValueKey('graph-controls'));
      final viewport = find.descendant(of: find.byType(ProductNoteGraph), matching: find.byType(AspectRatio));

      for (final btn in [zoomIn, zoomOut, fit]) {
        expect(btn, findsOneWidget);
        expect(tester.getSize(btn).width, greaterThanOrEqualTo(44));
        expect(tester.getSize(btn).height, greaterThanOrEqualTo(44));
      }
      expect(find.byTooltip(l.productZoomIn), findsOneWidget);
      expect(find.byTooltip(l.uiZoomOut), findsOneWidget);
      expect(find.byTooltip(l.uiFitIdeas), findsOneWidget);

      // Anchor to logical bottom-end corner.
      final vpRect = tester.getRect(viewport);
      final ctrlRect = tester.getRect(controls);
      if (lang == 'en') {
        expect(ctrlRect.right, greaterThan(vpRect.center.dx));
      } else {
        expect(ctrlRect.left, lessThan(vpRect.center.dx));
      }
      expect(ctrlRect.bottom, greaterThan(vpRect.center.dy));

      final nodeA = find.byKey(ValueKey('graph-node-${r.workspace.graph.nodes.first.id}'));
      final nodeB = find.byKey(ValueKey('graph-node-${r.workspace.graph.nodes.last.id}'));
      final initialDist = (tester.getCenter(nodeA) - tester.getCenter(nodeB)).distance;

      await tapVisible(tester, zoomIn);
      final zoomedInDist = (tester.getCenter(nodeA) - tester.getCenter(nodeB)).distance;
      expect(zoomedInDist, greaterThan(initialDist * 1.1));

      await tapVisible(tester, zoomOut);
      await tapVisible(tester, zoomOut);
      final zoomedOutDist = (tester.getCenter(nodeA) - tester.getCenter(nodeB)).distance;
      expect(zoomedOutDist, lessThan(initialDist));

      await tapVisible(tester, fit);
      final fittedDist = (tester.getCenter(nodeA) - tester.getCenter(nodeB)).distance;
      expect((fittedDist - initialDist).abs(), lessThan(1.0));

      expect(tester.takeException(), isNull);
      await cleanup(tester);
    });
  }

  testWidgets('ProductMeScreen displays edit cue beside profile name and opens editor', (tester) async {
    final r = await boot(tester, locale: const Locale('en'));
    await r.session.login('reader@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('nav-3')));

    final cue = find.byKey(const ValueKey('me-edit-name-cue'));
    expect(cue, findsOneWidget);
    final l = tester.element(find.byType(Scaffold).first).l10n;
    expect(find.bySemanticsLabel(RegExp(l.rdEditName)), findsOneWidget);
    await tapVisible(tester, cue);
    expect(find.text(l.rdSave), findsOneWidget);
    expect(tester.takeException(), isNull);
    await cleanup(tester);
  });

  testWidgets('ProductConversationScreen appends ellipsis only to truncated source chips', (tester) async {
    final repo = _SearchAndSourceRepo();
    addTearDown(() => unawaited(repo.stream.close()));
    final r = await boot(tester, knowledge: repo, locale: const Locale('en'));
    await r.session.login('reader@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('nav-2')));
    final l = tester.element(find.byType(Scaffold).first).l10n;

    await tapVisible(tester, find.text(l.rdChips0));
    expect(find.text('Quarterly arch…'), findsOneWidget);
    expect(find.text('Short title'), findsOneWidget);
    expect(find.text('Short title…'), findsNothing);
    expect(tester.takeException(), isNull);
    await cleanup(tester);
  });
}
