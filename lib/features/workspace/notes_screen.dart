import '../../core/widgets/smart_text.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/product_runtime.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_search.dart';
import '../../core/widgets/navigation_inset.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../data/product/models.dart';
import '../../l10n/localizations.dart';
import '../account/profile_name_sheet.dart';
import 'idea_card.dart';
import 'product_widgets.dart';
import 'note_undo_feedback.dart';

final _placeholderTitlePattern = RegExp('placeholder|no substantive', caseSensitive: false);

String rdNoteTitle(BuildContext context, String? title, String content) {
  final value = title?.trim();
  if (value != null && value.isNotEmpty && !_placeholderTitlePattern.hasMatch(value)) {
    return value;
  }
  final firstLine = content.trim().split('\n').firstOrNull?.trim();
  return firstLine != null && firstLine.isNotEmpty ? firstLine : context.l10n.rdUntitled;
}

class ProductNotesScreen extends StatefulWidget {
  const ProductNotesScreen({super.key});
  @override
  State<ProductNotesScreen> createState() => _ProductNotesScreenState();
}

class _ProductNotesScreenState extends State<ProductNotesScreen> {
  Timer? _search;
  String? _tag;
  bool _promptScheduled = false, _showPrompt = false;
  void _namePrompt(ProductRuntime r) {
    if (_promptScheduled || !r.profile.needsNamePrompt) return;
    _promptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !r.profile.needsNamePrompt) return;
      setState(() => _showPrompt = true);
      await r.profile.claimNamePrompt();
    });
  }

  @override
  void dispose() {
    _search?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ProductView(
    listenTo: (r) => [r.workspace, r.profile, r.tags, r.undo],
    builder: (context, r) {
      final w = r.workspace, l = context.l10n;
      _namePrompt(r);
      if (_tag != null && !r.tags.tags.any((t) => t.id == _tag)) _tag = null;
      final greeting = r.profile.name == null ? l.rdNeutralGreeting : l.rdGreet(rdIsolate(r.profile.name!));
      final empty =
          !w.loading &&
          w.failure == null &&
          w.notes.where((n) => !r.undo.hiddenIds.contains(n.id)).isEmpty &&
          w.results == null;
      final children = <Widget>[
        if (_showPrompt && r.profile.name == null)
          RdCard(
            ai: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                RdText(l.rdNamePrompt, weight: FontWeight.w600),
                Row(
                  children: [
                    Expanded(
                      child: RdButton(
                        l.rdAddName,
                        onPressed: () async {
                          await editProfileName(context, r.profile);
                          if (mounted && r.profile.name != null) setState(() => _showPrompt = false);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(onPressed: () => setState(() => _showPrompt = false), child: SmartText(l.rdLater)),
                  ],
                ),
              ],
            ),
          ),
        NoteUndoFeedback(runtime: r),
        if (r.tags.failure != null)
          ProductFailureView(r.tags.failure!, onRetry: () => r.tags.bind(r.session.account?.id)),
        if (r.profile.failure != null)
          ProductFailureView(
            r.profile.failure!,
            onRetry: () => r.profile.bind(
              r.session.account?.id,
              r.session.account?.email ?? '',
              serverName: r.session.account?.name,
            ),
          ),
        if (w.failure != null) ProductFailureView(w.failure!, onRetry: w.retryWorkspace),
        if (w.loading)
          const Padding(
            padding: EdgeInsets.all(36),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (empty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 8),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: context.rd.purpleSoft, borderRadius: BorderRadius.circular(18)),
                  child: RdIcon('spark', color: context.rd.purple),
                ),
                const SizedBox(height: 10),
                RdText(l.rdFirst, size: 19, weight: FontWeight.w700, align: TextAlign.center),
                const SizedBox(height: 4),
                RdText(l.rdFl, color: context.rd.muted, align: TextAlign.center),
                const SizedBox(height: 16),
                RdButton(l.rdStart, full: false, onPressed: () => context.go('/add')),
              ],
            ),
          ),
        if (!empty) ...[
          RdSearch(
            key: ValueKey('search-${w.selectedProjectId}'),
            value: w.query,
            label: l.rdSearch,
            onChanged: (v) {
              w.query = v;
              _search?.cancel();
              if (v.trim().isEmpty) {
                unawaited(w.search(v));
                return;
              }
              final scope = w.scope;
              _search = Timer(const Duration(milliseconds: 350), () {
                if (mounted && scope == w.scope) unawaited(w.search(v));
              });
            },
            onSubmitted: (v) {
              _search?.cancel();
              w.search(v);
            },
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              spacing: 8,
              children: [
                RdChip(l.rdAll, selected: _tag == null, onPressed: () => setState(() => _tag = null)),
                for (final t in r.tags.tags)
                  RdChip(t.label, selected: _tag == t.id, onPressed: () => setState(() => _tag = t.id)),
              ],
            ),
          ),
          if (w.searchFailure != null) ProductFailureView(w.searchFailure!, onRetry: () => w.search(w.query)),
          if (w.searching)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ];
      return RdPage(
        title: greeting,
        header: empty ? const SizedBox.shrink() : null,
        body: RefreshIndicator(
          onRefresh: w.retryWorkspace,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverList.list(children: children),
                    if (!empty) ..._noteSlivers(context, r),
                    if (ProductEnvironment.previewOf(context)) const SliverToBoxAdapter(child: DevelopmentBanner()),
                  ],
                ),
              ),
              const SliverToBoxAdapter(child: NavigationInsetSpacer(extra: 16)),
            ],
          ),
        ),
      );
    },
  );
  List<Widget> _noteSlivers(BuildContext context, ProductRuntime r) {
    final w = r.workspace, l = context.l10n;
    final hidden = r.undo.hiddenIds;
    bool visible(String id) => !hidden.contains(id) && (_tag == null || r.tags.assignments[id]?.contains(_tag) == true);

    const emptyPadding = EdgeInsets.symmetric(vertical: 36, horizontal: 8);
    final noNotes = SliverToBoxAdapter(
      child: Padding(
        padding: emptyPadding,
        child: RdText(l.rdNone, color: context.rd.muted, align: TextAlign.center),
      ),
    );
    final results = w.results;
    if (results != null) {
      final values = results.where((note) => visible(note.noteId)).toList();
      return [
        if (values.isEmpty && !w.searching) noNotes,
        SliverList.builder(
          itemCount: values.length,
          itemBuilder: (context, index) {
            final note = values[index];
            return _card(context, r, note.noteId, note.title, note.content);
          },
        ),
      ];
    }

    final today = <KnowledgeNote>[], earlier = <KnowledgeNote>[];
    final now = DateTime.now();
    for (final note in w.notes) {
      if (!visible(note.id)) continue;
      final local = note.createdAt.toLocal();
      (DateUtils.isSameDay(local, now) ? today : earlier).add(note);
    }
    return [
      if (today.isEmpty && earlier.isEmpty && !w.loading) noNotes,
      for (final (label, top, notes) in [(l.rdToday, 12.0, today), (l.rdEarlier, today.isEmpty ? 12.0 : 2.0, earlier)])
        if (notes.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(2, top, 2, 8),
              child: RdText(label, size: 13, color: context.rd.muted),
            ),
          ),
          SliverList.builder(
            itemCount: notes.length,
            itemBuilder: (context, index) {
              final note = notes[index];
              return _card(context, r, note.id, note.title, note.content, processing: note.processing.pending);
            },
          ),
        ],
    ];
  }

  Widget _card(
    BuildContext context,
    ProductRuntime r,
    String id,
    String? title,
    String content, {
    bool processing = false,
  }) => ProductIdeaCard(
    key: ValueKey('product-note-$id'),
    title: rdNoteTitle(context, title, content),
    content: content,
    tags: r.tags.forNote(id),
    processing: processing,
    onOpen: () => context.push('/note/$id'),
  );
}
