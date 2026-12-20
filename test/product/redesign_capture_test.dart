import 'package:fikra/core/widgets/redesign_widgets.dart';
import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart' show loadAppFonts;
import 'navigation_test.dart' show boot, cleanup, tapVisible;
import 'voice_save_lifecycle_test.dart' show VoiceSaveRepository;

void main() {
  setUpAll(loadAppFonts);
  for (final lang in ['ar', 'en']) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('Capture preserves the editable draft, appends real transcripts once and fits $lang $scale', (
        tester,
      ) async {
        final r = await boot(
          tester,
          locale: Locale(lang),
          scale: scale,
          size: const Size(360, 800),
          knowledge: VoiceSaveRepository(),
        );
        await r.session.login('other@example.invalid', 'fixture-only');
        await tester.pumpAndSettle();
        await tapVisible(tester, find.byKey(const ValueKey('nav-add')));
        final l = tester.element(find.byKey(const ValueKey('save-product-note'))).l10n;
        expect(find.text(l.uxCaptureHint), findsNothing);
        expect(find.text(l.uxCaptureDetails), findsNothing);
        final content = find.descendant(
          of: find.byKey(ValueKey('capture-content-${r.workspace.selectedProjectId}')),
          matching: find.byType(TextField),
        );
        await tester.enterText(content, 'بداية الفكرة');
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(content).textDirection, TextDirection.rtl);
        await tapVisible(tester, find.text(l.rdAddt));
        final title = find.descendant(
          of: find.byKey(ValueKey('capture-title-${r.workspace.selectedProjectId}')),
          matching: find.byType(TextField),
        );
        await tester.enterText(title, 'My title');
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await r.capture.start();
        await r.capture.stop();
        await tester.pumpAndSettle();
        final transcribeBtn = find.byKey(const ValueKey('transcribe-product-voice'));
        await tester.dragUntilVisible(transcribeBtn, find.byType(ListView).first, const Offset(0, -160));
        await tapVisible(tester, transcribeBtn);
        expect(r.workspace.draft.content, 'بداية الفكرة\n\nReviewed voice text');
        await tester.pump();
        await tester.pump();
        expect(r.workspace.draft.content, 'بداية الفكرة\n\nReviewed voice text');
        await tapVisible(tester, find.byTooltip(l.rdCancel));
        expect(r.capture.active, isFalse);
        await tapVisible(tester, find.byKey(const ValueKey('nav-add')));
        expect(tester.widget<TextField>(content).controller!.text, 'بداية الفكرة\n\nReviewed voice text');
        expect(tester.widget<TextField>(title).controller!.text, 'My title');
        await tapVisible(tester, find.byKey(const ValueKey('save-product-note')));
        expect(r.workspace.notes.single.content, 'بداية الفكرة\n\nReviewed voice text');
        expect(tester.takeException(), isNull);
        await cleanup(tester);
      });
    }
  }

  testWidgets('Capture wraps multiple draft tags horizontally and truncates long tag labels cleanly', (tester) async {
    final r = await boot(tester, locale: const Locale('en'), size: const Size(360, 800));
    await r.session.login('other@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('nav-add')));

    final alpha = (await r.tags.create('Alpha'))!;
    final beta = (await r.tags.create('Beta'))!;
    final gamma = (await r.tags.create('Gamma'))!;
    const longLabel =
        'A very long tag label that should truncate cleanly inside the two hundred forty pixel limited box';
    final longTag = (await r.tags.create(longLabel))!;
    r.workspace.updateDraft(tagIds: {alpha.id, beta.id, gamma.id, longTag.id});
    await tester.pumpAndSettle();

    final viewport = find.byKey(const ValueKey('capture-editor-viewport'));
    final tagWrap = find.descendant(of: viewport, matching: find.byType(Wrap));
    expect(tagWrap, findsOneWidget);

    final alphaChip = find.ancestor(of: find.text('Alpha'), matching: find.byType(RdChip));
    final betaChip = find.ancestor(of: find.text('Beta'), matching: find.byType(RdChip));
    final longChip = find.ancestor(of: find.text(longLabel), matching: find.byType(RdChip));

    final alphaRect = tester.getRect(alphaChip);
    final betaRect = tester.getRect(betaChip);
    final longRect = tester.getRect(longChip);

    expect(betaRect.top, closeTo(alphaRect.top, 1.0), reason: 'short tags should flow horizontally on the same row');
    expect(betaRect.left, greaterThan(alphaRect.right));
    expect(longRect.top, greaterThan(alphaRect.top), reason: 'overflowing tags should wrap to the next line');
    expect(longRect.width, lessThanOrEqualTo(264), reason: 'long tag should truncate within RdChip 240px LimitedBox');
    expect(tester.takeException(), isNull);
    await cleanup(tester);
  });

  testWidgets('Capture Start over clears draft with confirmation and keeps header Undo after hiding banner', (
    tester,
  ) async {
    final r = await boot(tester, locale: const Locale('en'), size: const Size(360, 800));
    await r.session.login('other@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('nav-add')));
    final l = tester.element(find.byKey(const ValueKey('save-product-note'))).l10n;
    final content = find.descendant(
      of: find.byKey(ValueKey('capture-content-${r.workspace.selectedProjectId}')),
      matching: find.byType(TextField),
    );
    await tester.enterText(content, 'Draft to clear and restore');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('composer-clear')), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('composer-clear')));
    await tapVisible(tester, find.text(l.rdClearAction));
    expect(r.workspace.draft.content, isEmpty);
    expect(find.byKey(const ValueKey('composer-transcript-banner')), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('composer-transcript-hide')));
    expect(find.byKey(const ValueKey('composer-transcript-banner')), findsNothing);
    // Header Undo remains available even after hiding the bottom banner.
    expect(find.byKey(const ValueKey('composer-undo')), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('composer-undo')));
    expect(r.workspace.draft.content, 'Draft to clear and restore');
    expect(tester.takeException(), isNull);
    await cleanup(tester);
  });
}
