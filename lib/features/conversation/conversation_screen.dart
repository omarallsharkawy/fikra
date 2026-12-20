import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/navigation_inset.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/smart_input.dart';
import '../../data/product/models.dart';
import '../../l10n/localizations.dart';
import '../workspace/product_widgets.dart';
import 'conversation_controller.dart';

class ProductConversationScreen extends StatefulWidget {
  const ProductConversationScreen({super.key});
  @override
  State<ProductConversationScreen> createState() => _ProductConversationScreenState();
}

class _ProductConversationScreenState extends State<ProductConversationScreen> {
  final _scroll = ScrollController();
  String? _conversation;
  (String?, int, SendState, double)? _signature;
  bool _follow = true, _starting = false, _scrollScheduled = false;
  bool _scrolling = false;
  ConversationController? _attachedChat;
  ValueListenable<TickerModeData>? _tickerMode;
  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scrolling && _scroll.hasClients) _follow = _scroll.position.extentAfter < 80;
    });
  }

  void _scheduleScroll() {
    if (!_follow || _scrollScheduled || _tickerMode?.value.enabled != true) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_follow || !_scroll.hasClients || _tickerMode?.value.enabled != true) return;
      final chat = _attachedChat;
      final hasMessages = (chat?.current?.messages.isNotEmpty ?? false) || (chat?.preview.isNotEmpty ?? false);
      final position = _scroll.position;
      final target = hasMessages ? position.maxScrollExtent : position.minScrollExtent;
      if ((position.pixels - target).abs() <= 1) return;
      _scrolling = true;
      _scroll.jumpTo(target);
      _scrolling = false;
      // The lazy list may refine its estimated extent after a jump.
      if (hasMessages) _scheduleScroll();
    });
  }

  void _observe(BuildContext context, ConversationController c) {
    _tickerMode = TickerMode.getValuesNotifier(context);
    if (!identical(_attachedChat, c)) {
      _attachedChat?.previewListenable.removeListener(_scheduleScroll);
      _attachedChat = c;
      c.previewListenable.addListener(_scheduleScroll);
      _signature = null;
      _follow = true;
    }
    final id = c.current?.conversation.id;
    if (_conversation != id) {
      _conversation = id;
      _follow = true;
    }
    final signature = (id, c.current?.messages.length ?? 0, c.sendState, MediaQuery.viewInsetsOf(context).bottom);
    if (_signature == signature) return;
    _signature = signature;
    _scheduleScroll();
  }

  Future<void> _ask(ConversationController c, String question, bool Function() scopeIsCurrent) async {
    if (_starting ||
        c.loading ||
        c.sendState == SendState.sending ||
        c.sendState == SendState.uncertain ||
        c.sendState == SendState.reconciling) {
      return;
    }
    final account = c.accountId, project = c.projectId;
    setState(() => _starting = true);
    try {
      if (c.current == null) {
        c.updateDraft(question);
        await c.create();
      }
      if (!mounted || !scopeIsCurrent() || c.accountId != account || c.projectId != project || c.current == null) {
        return;
      }
      c.updateDraft(question);
      if (c.canSend) await c.send();
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    _attachedChat?.previewListenable.removeListener(_scheduleScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ProductView(
    listenTo: (r) => [r.workspace, r.chat],
    builder: (context, r) {
      final c = r.chat, w = r.workspace, l = context.l10n;
      _observe(context, c);
      final scope = w.scope;
      final current = c.current;
      final messages = current?.messages ?? const <KnowledgeMessage>[];
      final locked =
          _starting ||
          c.loading ||
          c.sendState == SendState.sending ||
          c.sendState == SendState.uncertain ||
          c.sendState == SendState.reconciling;
      final empty = c.current == null || c.current!.messages.isEmpty;
      final scopedProject = w.projects.any((p) => !p.isGeneral);
      final children = <Widget>[
        if (scopedProject)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: RdChip(l.uxProjectContext(rdIsolate(w.selected?.name ?? '')), small: true),
          ),
        if (w.failure != null) ProductFailureView(w.failure!, onRetry: w.retryWorkspace),
        if (c.failure != null)
          ProductFailureView(c.failure!, onRetry: c.sendState == SendState.uncertain ? c.reconcile : c.reloadList),
        if (c.loading || c.sendState == SendState.reconciling)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (!c.loading && empty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 36),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: context.rd.purpleSoft, borderRadius: BorderRadius.circular(18)),
                  child: Center(child: RdIcon('spark', color: context.rd.purple)),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: RdText(
                    l.rdHello(w.notes.length),
                    size: 22,
                    height: 1.32,
                    weight: FontWeight.w600,
                    serif: true,
                    color: context.rd.text,
                    align: TextAlign.center,
                  ),
                ),
                if (w.notes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: RdButton(
                      l.rdStart,
                      full: false,
                      onPressed: () => context.go('/add'),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final q in [
                          l.rdChips0,
                          l.rdChips1,
                          l.rdChips2,
                          for (final n in w.notes.where((n) => (n.title ?? '').trim().isNotEmpty).take(1))
                            l.askSuggestion(n.title!.trim()),
                        ])
                          _ConversationChip(
                            q,
                            size: 14,
                            color: context.rd.muted,
                            onTap: locked
                                ? null
                                : () => _ask(c, q, () => scope == w.scope && identical(_attachedChat, c)),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ];
      final afterMessages = <Widget>[
        if (c.current != null) ...[
          SelectionContainer.disabled(
            child: RepaintBoundary(
              child: ValueListenableBuilder<String>(
                valueListenable: c.previewListenable,
                builder: (context, preview, _) =>
                    preview.isEmpty ? const SizedBox.shrink() : _MessageBubble.preview(preview),
              ),
            ),
          ),
          if (c.sendState == SendState.uncertain)
            RdButton(
              l.rdCheckConversation,
              key: const ValueKey('reconcile-chat'),
              primary: false,
              onPressed: c.reconcile,
            ),
          if (c.sendState == SendState.reviewed) RdText(l.rdReviewConversation, size: 13, color: context.rd.muted),
        ],
      ];
      final visibleHeight =
          MediaQuery.sizeOf(context).height -
          MediaQuery.viewInsetsOf(context).bottom -
          MediaQuery.paddingOf(context).vertical;
      final lineHeight = MediaQuery.textScalerOf(context).scale(15) * 1.6;
      final composerLines = ((visibleHeight - 68 - 46 - 80) / lineHeight).floor().clamp(1, 5);
      return RdPage(
        title: l.rdAsktt,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            if (w.selected != null)
              InkWell(
                borderRadius: BorderRadius.circular(99),
                onTap: () => context.push('/settings/projects'),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 38, maxWidth: 108),
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: context.rd.surface,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: context.rd.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 3,
                    children: [
                      Flexible(child: RdText(w.selected!.name, size: 12.5, weight: FontWeight.w500, height: 1.2, lines: 1)),
                      Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: context.rd.muted),
                    ],
                  ),
                ),
              ),
            RdIconButton(
              'plus',
              key: const ValueKey('new-conversation'),
              label: l.rdNewc,
              circled: true,
              color: context.rd.muted,
              onPressed: locked ? null : c.create,
            ),
            RdIconButton(
              'hist',
              key: const ValueKey('conversation-history'),
              label: l.rdHist,
              circled: true,
              color: context.rd.muted,
              onPressed: () => context.push('/conversations'),
            ),
          ],
        ),
        body: CustomScrollView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverList.list(children: children),
                  SliverList.builder(
                    itemCount: messages.length,
                    itemBuilder: (context, index) => _MessageBubble(messages[index]),
                  ),
                  SliverList.list(children: afterMessages),
                ],
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
        ),
        footer: NavigationInsetPadding(
          child: _ChatComposer(
            key: ValueKey('chat-draft-${current?.conversation.id ?? 'new'}'),
            controller: c,
            maxLines: composerLines,
            locked: locked,
            onSend: () {
              if (c.current == null) {
                _ask(c, c.draft, () => scope == w.scope && identical(_attachedChat, c));
              } else {
                c.send();
              }
            },
          ),
        ),
      );
    },
  );
}

String _formatSourceTitle(String title) {
  final chars = title.characters;
  return chars.length > 14 ? '${chars.take(14).toString().trimRight()}…' : title;
}

class _ConversationChip extends StatelessWidget {
  const _ConversationChip(this.label, {this.size = 13, this.onTap, this.small = false, this.color});
  final String label;
  final double size;
  final VoidCallback? onTap;
  final bool small;
  final Color? color;
  @override
  Widget build(BuildContext context) => Material(
    color: small ? context.rd.purpleSoft : context.rd.surface2,
    shape: StadiumBorder(side: BorderSide(color: context.rd.line)),
    child: InkWell(
      borderRadius: BorderRadius.circular(99),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: small ? 11 : 13, vertical: 4),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: RdText(label, size: size, color: color, align: TextAlign.center),
          ),
        ),
      ),
    ),
  );
}

class _MessageBubble extends StatefulWidget {
  const _MessageBubble(this.message) : preview = null;
  const _MessageBubble.preview(this.preview) : message = null;
  final KnowledgeMessage? message;
  final String? preview;
  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<_MessageBubble> {
  bool _copied = false;

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final user = message?.role == 'user', l = context.l10n, streaming = message == null;
    final sources = <String, NoteSourceReference>{
      for (final source in message?.sources ?? const <NoteSourceReference>[]) source.noteId: source,
    };
    if (user) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: FractionallySizedBox(
          widthFactor: .84,
          child: Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: context.rd.surface2,
              borderRadius: const BorderRadiusDirectional.only(
                topStart: Radius.circular(18),
                topEnd: Radius.circular(18),
                bottomStart: Radius.circular(18),
                bottomEnd: Radius.circular(6),
              ),
              border: Border.all(color: context.rd.line),
            ),
            child: SelectionArea(
              child: RdText(
                message!.content,
                selectable: false,
                key: ValueKey('message-${message.id}'),
              ),
            ),
          ),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsetsDirectional.fromSTEB(2, 4, 2, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.rd.line.withValues(alpha: 0.65))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Row(
            spacing: 6,
            children: [
              RdIcon('spark', size: 15, color: context.rd.purple),
              RdText(l.rdBrandWordmark, size: 11, weight: FontWeight.w700, color: context.rd.purple),
              const Spacer(),
              if (!streaming && message.content.trim().isNotEmpty)
                IconButton(
                  tooltip: 'Copy answer',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                  onPressed: () => _copy(message.content),
                  icon: Icon(_copied ? Icons.check : Icons.copy_outlined, size: 15, color: _copied ? context.rd.green : context.rd.muted),
                ),
            ],
          ),
          if (streaming)
            RdText(
              widget.preview!,
              selectable: false,
              key: const ValueKey('chat-preview'),
            )
          else
            SelectionArea(
              child: RdText(
                message.content,
                selectable: false,
                key: ValueKey('message-${message.id}'),
              ),
            ),
          if (streaming)
            Semantics(liveRegion: true, child: RdText(l.rdReplying, size: 13, color: context.rd.muted)),
          if (message?.supported == false)
            RdText(l.productNotSupportedByThisProjectSKnowledge, size: 13, color: context.rd.muted),
          if (sources.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _ConversationChip(l.rdBased(sources.length), small: true, size: 12),
                  for (final source in sources.values)
                    Semantics(
                      key: ValueKey('chat-source-${source.noteId}'),
                      label: source.title ?? l.rdUntitled,
                      child: _ConversationChip(
                        _formatSourceTitle(source.title ?? l.rdUntitled),
                        onTap: () => context.push('/note/${source.noteId}'),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ChatComposer extends StatefulWidget {
  const _ChatComposer({
    super.key,
    required this.controller,
    required this.maxLines,
    required this.locked,
    required this.onSend,
  });
  final int maxLines;
  final ConversationController controller;
  final bool locked;
  final VoidCallback onSend;
  @override
  State<_ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<_ChatComposer> {
  late final _text = TextEditingController(text: widget.controller.draft);
  @override
  void didUpdateWidget(_ChatComposer old) {
    super.didUpdateWidget(old);
    final value = widget.controller.draft;
    if (_text.text != value) {
      _text.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Container(
      margin: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 10),
      padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 6, 4),
      decoration: BoxDecoration(
        color: context.rd.surface,
        border: Border.all(color: context.rd.line),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 8,
        children: [
          Expanded(
            child: SmartInput(
              key: const ValueKey('chat-question'),
              controller: _text,
              onChanged: c.updateDraft,
              style: RdTokens.style(context),
              keyboardType: TextInputType.multiline,
              minLines: 1,
              maxLines: widget.maxLines,
              decoration: InputDecoration(
                hintText: context.l10n.rdPh,
                hintStyle: RdTokens.style(context, color: context.rd.muted),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          ValueListenableBuilder<int>(
            valueListenable: c.draftListenable,
            builder: (context, _, _) {
              final retryReady = c.retryAt == null || !DateTime.now().isBefore(c.retryAt!);
              final canSend =
                  !widget.locked &&
                  (c.current != null
                      ? c.canSend
                      : c.accountId != null && c.projectId != null && c.draft.trim().isNotEmpty && retryReady);
              return Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  if (c.sendState == SendState.sending)
                    Container(
                      decoration: BoxDecoration(
                        color: context.rd.redSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: IconButton(
                        key: const ValueKey('stop-chat'),
                        tooltip: context.l10n.productStopWaiting,
                        onPressed: c.interrupt,
                        icon: Icon(Icons.stop_rounded, color: context.rd.red),
                      ),
                    ),
                  Container(
                    decoration: BoxDecoration(
                      color: canSend ? context.rd.lime : context.rd.surface2,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: RdIconButton(
                      'send',
                      key: const ValueKey('send-chat'),
                      label: context.l10n.productSend,
                      color: canSend ? context.rd.onLime : context.rd.muted,
                      onPressed: canSend ? widget.onSend : null,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class ProductConversationHistoryScreen extends StatelessWidget {
  const ProductConversationHistoryScreen({super.key});
  @override
  Widget build(BuildContext context) => ProductView(
    listenTo: (r) => [r.chat],
    builder: (context, r) {
      final c = r.chat;
      final locked = c.loading || c.sendState == SendState.sending;
      final conversations = c.conversations;
      final scope = r.workspace.scope;
      void back() => context.canPop() ? context.pop() : context.go('/ask');
      return RdPage(
        title: context.l10n.rdHist,
        back: back,
        trailing: RdIconButton(
          're',
          label: context.l10n.productReloadHistoryList,
          onPressed: locked ? null : c.reloadList,
        ),
        body: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverList.list(
                    children: [
                      RdButton(
                        context.l10n.rdNewc,
                        primary: false,
                        key: const ValueKey('new-from-history'),
                        onPressed: locked
                            ? null
                            : () async {
                                final previous = c.current?.conversation.id;
                                await c.create();
                                if (context.mounted &&
                                    scope == r.workspace.scope &&
                                    c.current != null &&
                                    c.current!.conversation.id != previous) {
                                  back();
                                }
                              },
                      ),
                      const SizedBox(height: 16),
                      if (c.failure != null) ProductFailureView(c.failure!, onRetry: locked ? null : c.reloadList),
                      if (c.loading) const Center(child: CircularProgressIndicator()),
                      if (!c.loading && c.conversations.isEmpty)
                        RdText(context.l10n.uxNoConversations, color: context.rd.muted),
                    ],
                  ),
                  SliverList.builder(
                    itemCount: conversations.length,
                    itemBuilder: (context, index) {
                      final conversation = conversations[index];
                      final active = c.current?.conversation.id == conversation.id;
                      final accent = context.rd.dark ? context.rd.limeBright : context.rd.lime;
                      final iconColor = locked
                          ? context.rd.muted
                          : active
                          ? accent
                          : context.rd.muted;
                      return Semantics(
                        selected: active,
                        child: RdCard(
                          key: ValueKey('open-conversation-${conversation.id}'),
                          borderColor: active ? accent.withValues(alpha: 0.7) : null,
                          borderWidth: active ? 1.5 : 1,
                          onTap: locked
                              ? null
                              : () async {
                                  await c.open(conversation.id);
                                  if (context.mounted &&
                                      scope == r.workspace.scope &&
                                      c.failure == null &&
                                      c.current?.conversation.id == conversation.id) {
                                    back();
                                  }
                                },
                          child: Row(
                            spacing: 12,
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: active ? accent.withValues(alpha: 0.14) : context.rd.surface2,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: RdIcon('ask', size: 18, color: iconColor),
                              ),
                              Expanded(
                                child: RdText(
                                  conversation.title ?? context.l10n.rdNewc,
                                  size: 16,
                                  height: 1.35,
                                  weight: active ? FontWeight.w600 : FontWeight.w500,
                                  serif: true,
                                  color: locked ? context.rd.muted : null,
                                ),
                              ),
                              if (active)
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
                                ),
                              RdIcon('chev', size: 16, color: iconColor, flip: true),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  SliverList.list(
                    children: [
                      if (c.current != null) ...[
                        const SizedBox(height: 24),
                        RdButton(
                          context.l10n.productDeleteConversation2,
                          danger: true,
                          icon: 'del',
                          onPressed: locked
                              ? null
                              : () async {
                                  final id = c.current!.conversation.id;
                                  final yes = await rdConfirm(
                                    context,
                                    title: context.l10n.productDeleteConversation,
                                    message: context.l10n.productThisDeletesTheConversationAndMessagesWhileKeeping,
                                    confirm: context.l10n.productDelete,
                                    danger: true,
                                  );
                                  if (yes &&
                                      context.mounted &&
                                      scope == r.workspace.scope &&
                                      c.current?.conversation.id == id) {
                                    await c.deleteCurrent();
                                  }
                                },
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SliverToBoxAdapter(child: NavigationInsetSpacer(extra: 16)),
          ],
        ),
      );
    },
  );
}
