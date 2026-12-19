import 'dart:async';

import 'package:fikra/core/widgets/redesign_widgets.dart';
import 'package:fikra/data/product/development/development_knowledge.dart';
import 'package:fikra/data/product/models.dart';
import 'package:fikra/features/conversation/conversation_screen.dart';
import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart' show loadAppFonts;
import 'navigation_test.dart' show boot, cleanup, tapVisible;

class StreamingRepository extends DevelopmentKnowledgeRepository {
  StreamingRepository() : super(stepDelay: Duration.zero);
  int creates = 0, deletes = 0;
  bool failCreate = false;
  final sent = <String>[];
  final stream = StreamController<ChatEvent>.broadcast();
  late Conversation created;
  ConversationHistory? completed;
  @override
  Future<Conversation> createConversation(String accountId, String projectId) async {
    creates++;
    if (failCreate) throw const ProductFailure(FailureKind.unavailable);
    return created = await super.createConversation(accountId, projectId);
  }

  @override
  Stream<ChatEvent> send(String accountId, String conversationId, String text) {
    sent.add(text);
    return stream.stream;
  }

  void finish(KnowledgeNote note) {
    final user = KnowledgeMessage(
      id: 'server-user-${sent.length}',
      role: 'user',
      content: sent.last,
      supported: null,
      createdAt: DateTime(2026),
    );
    final reply = KnowledgeMessage(
      id: 'server-answer-${sent.length}',
      role: 'assistant',
      content: 'An authoritative repository answer.',
      supported: true,
      createdAt: DateTime(2026),
      sources: [NoteSourceReference(note.id, note.title)],
    );
    completed = ConversationHistory(created, [user, reply]);
    stream.add(ChatComplete(created, user, reply));
  }

  @override
  Future<ConversationHistory> history(String accountId, String conversationId) async =>
      completed?.conversation.id == conversationId ? completed! : await super.history(accountId, conversationId);
  @override
  Future<void> deleteConversation(String accountId, String conversationId) async {
    deletes++;
    await super.deleteConversation(accountId, conversationId);
    completed = null;
  }
}

void main() {
  setUpAll(loadAppFonts);
  for (final lang in ['en', 'ar']) {
    testWidgets('Ask creates only on intent, renders the stream and real citations, and manages history: $lang', (
      tester,
    ) async {
      final repo = StreamingRepository(), r = await boot(tester, knowledge: repo, locale: Locale(lang));
      addTearDown(() {
        unawaited(repo.stream.close());
      });
      await r.session.login('reader@example.invalid', 'fixture-only');
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('nav-2')));
      final l = tester.element(find.byType(Scaffold).first).l10n;
      expect(repo.creates, 0);
      expect(find.text(l.rdScope), findsNothing);
      await tapVisible(tester, find.text(l.rdChips0));
      expect(repo.creates, 1);
      expect(repo.sent, [l.rdChips0]);
      repo.stream.add(const ChatDelta('An actual streaming fragment'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-preview')), findsOneWidget);
      expect(find.text(l.rdBased(3)), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('chat-question')), 'My next question');
      repo.finish(r.workspace.notes.first);
      await tester.pumpAndSettle();
      expect(r.chat.draft, 'My next question');
      expect(find.byKey(const ValueKey('chat-preview')), findsNothing);
      expect(find.text('An authoritative repository answer.'), findsOneWidget);
      expect(find.text(l.rdBased(1)), findsOneWidget);

      final confirm = rdConfirm(
        tester.element(find.byType(ProductConversationScreen)),
        title: 'Confirmation',
        message: 'Stay on this screen',
        confirm: 'Continue',
      );
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text(l.rdCancel));
      expect(await confirm, isFalse);
      expect(find.byType(ProductConversationScreen), findsOneWidget);
      expect(r.chat.draft, 'My next question');
      r.chat.updateDraft('');
      await tester.pumpAndSettle();
      final note = r.workspace.notes.first;
      await tapVisible(tester, find.byKey(ValueKey('chat-source-${note.id}')));
      expect(r.workspace.detail!.id, note.id);
      await tapVisible(tester, find.byTooltip(l.rdHome));
      await tapVisible(tester, find.byKey(const ValueKey('conversation-history')));
      expect(find.byType(ListTile), findsNothing);
      final rowFinder = find.byKey(ValueKey('open-conversation-${repo.created.id}'));
      expect(tester.widget(rowFinder), isA<RdCard>());
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.byWidgetPredicate((w) => w is RdIcon && w.name == 'ask'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.byWidgetPredicate((w) => w is RdIcon && w.name == 'chev'),
        ),
        findsOneWidget,
      );
      await tapVisible(tester, rowFinder);
      expect(find.text('An authoritative repository answer.'), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('conversation-history')));
      final deleteButton = tester.widget<RdButton>(find.widgetWithText(RdButton, l.productDeleteConversation2));
      expect(deleteButton.danger, isTrue);
      expect(deleteButton.icon, 'del');
      await tapVisible(tester, find.text(l.productDeleteConversation2));
      await tapVisible(tester, find.text(l.productDelete));
      expect(repo.deletes, 1);
      expect(r.chat.current, isNull);
      expect(r.workspace.notes, hasLength(2));
      await tapVisible(tester, find.byTooltip(l.rdBack));
      expect(await r.workspace.saveProject('Focused project'), isTrue);
      await tester.pumpAndSettle();
      expect(find.text(l.rdScope), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is RdChip && widget.label == l.uxProjectContext(rdIsolate('Focused project')),
        ),
        findsOneWidget,
      );
      expect(r.chat.projectId, r.workspace.selectedProjectId);
      expect(tester.takeException(), isNull);
      await cleanup(tester);
    });

    testWidgets('Ask shows input bar on empty state, creates on Send, and stays ready after delete: $lang', (
      tester,
    ) async {
      final repo = StreamingRepository(), r = await boot(tester, knowledge: repo, locale: Locale(lang));
      addTearDown(() {
        unawaited(repo.stream.close());
      });
      await r.session.login('reader@example.invalid', 'fixture-only');
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('nav-2')));
      final l = tester.element(find.byType(Scaffold).first).l10n;

      // Empty state displays composer without creating a conversation.
      expect(r.chat.current, isNull);
      expect(repo.creates, 0);
      expect(find.byKey(const ValueKey('chat-draft-new')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-question')), findsOneWidget);
      expect(find.byKey(const ValueKey('send-chat')), findsOneWidget);
      expect(tester.widget<RdIconButton>(find.byKey(const ValueKey('send-chat'))).onPressed, isNull);

      // Whitespace-only input keeps Send disabled.
      await tester.enterText(find.byKey(const ValueKey('chat-question')), '   ');
      await tester.pumpAndSettle();
      expect(tester.widget<RdIconButton>(find.byKey(const ValueKey('send-chat'))).onPressed, isNull);

      // Typing a custom question enables Send; tapping Send creates and sends lazily.
      await tester.enterText(find.byKey(const ValueKey('chat-question')), 'What are my top priorities?');
      await tester.pumpAndSettle();
      expect(r.chat.draft, 'What are my top priorities?');
      expect(tester.widget<RdIconButton>(find.byKey(const ValueKey('send-chat'))).onPressed, isNotNull);

      await tapVisible(tester, find.byKey(const ValueKey('send-chat')));
      expect(repo.creates, 1);
      expect(repo.sent, ['What are my top priorities?']);
      expect(r.chat.current, isNotNull);
      expect(find.byKey(ValueKey('chat-draft-${repo.created.id}')), findsOneWidget);
      // Send is disabled while streaming.
      expect(tester.widget<RdIconButton>(find.byKey(const ValueKey('send-chat'))).onPressed, isNull);

      repo.finish(r.workspace.notes.first);
      await tester.pumpAndSettle();
      expect(r.chat.draft, isEmpty);
      expect(find.text('An authoritative repository answer.'), findsOneWidget);

      // Deleting the conversation returns to Ask with the input bar ready for a new question.
      await tapVisible(tester, find.byKey(const ValueKey('conversation-history')));
      await tapVisible(tester, find.text(l.productDeleteConversation2));
      await tapVisible(tester, find.text(l.productDelete));
      expect(r.chat.current, isNull);
      await tapVisible(tester, find.byTooltip(l.rdBack));
      expect(find.byKey(const ValueKey('chat-draft-new')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-question')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('chat-question')), 'Fresh question after delete');
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('send-chat')));
      expect(repo.creates, 2);
      expect(repo.sent.last, 'Fresh question after delete');
      repo.finish(r.workspace.notes.first);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await cleanup(tester);
    });
  }

  testWidgets('Ask preserves typed draft when conversation creation fails and allows retry', (tester) async {
    final repo = StreamingRepository()..failCreate = true;
    final r = await boot(tester, knowledge: repo, locale: const Locale('en'));
    addTearDown(() {
      unawaited(repo.stream.close());
    });
    await r.session.login('reader@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('nav-2')));

    const question = 'Do not lose this typed question';
    await tester.enterText(find.byKey(const ValueKey('chat-question')), question);
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('send-chat')));

    expect(repo.creates, 1);
    expect(repo.sent, isEmpty);
    expect(r.chat.current, isNull);
    expect(r.chat.failure?.kind, FailureKind.unavailable);
    expect(r.chat.draft, question);
    final field = find.descendant(of: find.byKey(const ValueKey('chat-question')), matching: find.byType(TextField));
    expect(tester.widget<TextField>(field).controller!.text, question);
    expect(tester.widget<RdIconButton>(find.byKey(const ValueKey('send-chat'))).onPressed, isNotNull);

    // Retrying once creation succeeds sends the preserved draft.
    repo.failCreate = false;
    await tapVisible(tester, find.byKey(const ValueKey('send-chat')));
    expect(repo.creates, 2);
    expect(repo.sent, [question]);
    repo.finish(r.workspace.notes.first);
    await tester.pumpAndSettle();
    expect(r.chat.draft, isEmpty);
    expect(tester.takeException(), isNull);
    await cleanup(tester);
  });

  testWidgets('Ask empty state keeps input bar and Send button above keyboard without overflow', (tester) async {
    addTearDown(() async {
      tester.view.resetViewInsets();
      if (tester.testTextInput.isRegistered) tester.testTextInput.hide();
      await cleanup(tester);
    });
    final r = await boot(tester, locale: const Locale('en'), size: const Size(360, 640));
    await r.session.login('reader@example.invalid', 'fixture-only');
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('nav-2')));
    expect(r.chat.current, isNull);

    final field = find.descendant(of: find.byKey(const ValueKey('chat-question')), matching: find.byType(TextField));
    final action = find.byKey(const ValueKey('send-chat'));
    await tester.enterText(field, 'Question while keyboard is open');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();

    final visibleBottom = 640.0 - 300.0;
    expect(tester.getRect(field).bottom, lessThanOrEqualTo(visibleBottom));
    expect(tester.getRect(action).bottom, lessThanOrEqualTo(visibleBottom));
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
