import '../../core/widgets/smart_text.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/product_runtime.dart';
import '../../app/product_state_providers.dart';
import '../../app/providers.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_search.dart';
import '../../core/widgets/navigation_inset.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../data/product/models.dart';
import '../../l10n/localizations.dart';
import '../account/profile_controller.dart';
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

class ProductNotesScreen extends ConsumerStatefulWidget {
  const ProductNotesScreen({super.key});
  @override
  ConsumerState<ProductNotesScreen> createState() => _ProductNotesScreenState();
}

enum _NotesTab { all, pinned, ideas }

class _ProductNotesScreenState extends ConsumerState<ProductNotesScreen> {
  final ScrollController _scrollController = ScrollController();
  Timer? _search;
  bool _promptScheduled = false, _showPrompt = false;
  _NotesTab _tab = _NotesTab.all;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 200) {
      ref.read(notesPageLimitProvider.notifier).loadMore();
    }
  }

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
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _runSearch(ProductRuntime r, String query, {required bool immediate}) {
    final w = r.workspace;
    w.query = query;
    _search?.cancel();
    unawaited(ref.read(productPreferencesStoreProvider).setLastSearch(query));
    if (immediate || query.trim().isEmpty) {
      unawaited(w.search(query));
      return;
    }
    final scope = w.scope;
    _search = Timer(const Duration(milliseconds: 350), () {
      if (mounted && scope == w.scope) unawaited(w.search(query));
    });
  }

  @override
  Widget build(BuildContext context) => ProductView(
    listenTo: (r) => [r.workspace, r.profile, r.tags, r.undo],
    builder: (context, r) {
      final w = r.workspace, l = context.l10n;
      _namePrompt(r);
      final rawTag = ref.watch(notesTagFilterProvider);
      final activeTag = rawTag != null && r.tags.tags.any((t) => t.id == rawTag) ? rawTag : null;
      final pageLimit = ref.watch(notesPageLimitProvider);
      final greeting = r.profile.name == null ? l.rdNeutralGreeting : l.rdGreet(rdIsolate(r.profile.name!));
      final empty =
          !w.loading &&
          w.failure == null &&
          w.notes.where((n) => !r.undo.hiddenIds.contains(n.id)).isEmpty &&
          w.results == null;
      return RdPage(
        title: greeting,
        trailing: w.selected == null
            ? null
            : Semantics(
                button: true,
                label: l.projectsTitle,
                child: InkWell(
                  key: const ValueKey('home-project-pill'),
                  borderRadius: BorderRadius.circular(99),
                  onTap: () => context.push('/settings/projects'),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 36, maxWidth: 126),
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: context.rd.surface,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: context.rd.line),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Flexible(
                          child: RdText(
                            w.selected!.name,
                            size: 12.5,
                            weight: FontWeight.w600,
                            height: 1.2,
                            lines: 1,
                          ),
                        ),
                        Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: context.rd.muted),
                      ],
                    ),
                  ),
                ),
              ),
        body: RefreshIndicator(
          onRefresh: () async {
            ref.read(notesPageLimitProvider.notifier).reset();
            await w.retryWorkspace();
          },
          child: CustomScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverList.list(
                      children: [
                        if (_showPrompt && r.profile.name == null)
                          _NotesNamePrompt(
                            profile: r.profile,
                            onDismiss: () => setState(() => _showPrompt = false),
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
                          const Padding(padding: EdgeInsets.all(36), child: Center(child: CircularProgressIndicator())),
                        if (empty) const _NotesEmptyState(),
                        if (!empty)
                          _NotesSearchControls(
                            runtime: r,
                            activeTab: _tab,
                            onTabSelected: (t) => setState(() => _tab = t),
                            selectedTag: activeTag,
                            onTagSelected: (id) => ref.read(notesTagFilterProvider.notifier).select(id),
                            onChanged: (v) => _runSearch(r, v, immediate: false),
                            onSubmitted: (v) => _runSearch(r, v, immediate: true),
                          ),
                      ],
                    ),
                    if (!empty) ..._noteSlivers(context, r, activeTag: activeTag, pageLimit: pageLimit),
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

  List<Widget> _noteSlivers(BuildContext context, ProductRuntime r, {required String? activeTag, required int pageLimit}) {
    final w = r.workspace, l = context.l10n;
    final hidden = r.undo.hiddenIds;
    bool visible(String id) =>
        !hidden.contains(id) && (activeTag == null || r.tags.assignments[id]?.contains(activeTag) == true);

    final noNotes = SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 8),
        child: RdText(l.rdNone, color: context.rd.muted, align: TextAlign.center),
      ),
    );
    final results = w.results;
    if (results != null) {
      final values = results.where((note) => visible(note.noteId)).take(pageLimit).toList();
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

    final visibleNotes = [
      for (final note in w.notes)
        if (visible(note.id) &&
            (_tab == _NotesTab.all ||
                (_tab == _NotesTab.pinned && note.isFavorite) ||
                (_tab == _NotesTab.ideas && !note.isFavorite)))
          note,
    ];
    final paged = visibleNotes.take(pageLimit);
    final today = <KnowledgeNote>[], earlier = <KnowledgeNote>[];
    final now = DateTime.now();
    for (final note in paged) {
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
              child: RdText(label, size: 12.5, weight: FontWeight.w600, color: context.rd.muted),
            ),
          ),
          SliverList.builder(
            itemCount: notes.length,
            itemBuilder: (context, index) {
              final note = notes[index];
              return _card(
                context,
                r,
                note.id,
                note.title,
                note.content,
                createdAt: note.createdAt,
                processing: note.processing.pending,
                favorite: note.isFavorite,
              );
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
    DateTime? createdAt,
    bool processing = false,
    bool favorite = false,
  }) => ProductIdeaCard(
    key: ValueKey('product-note-$id'),
    title: rdNoteTitle(context, title, content),
    content: content,
    tags: r.tags.forNote(id),
    createdAt: createdAt,
    processing: processing,
    favorite: favorite,
    onOpen: () => context.push('/note/$id'),
  );
}

class _NotesNamePrompt extends StatelessWidget {
  const _NotesNamePrompt({required this.profile, required this.onDismiss});
  final ProfileController profile;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return RdCard(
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
                    await editProfileName(context, profile);
                    if (profile.name != null) onDismiss();
                  },
                ),
              ),
              const SizedBox(width: 8),
              TextButton(onPressed: onDismiss, child: SmartText(l.rdLater)),
            ],
          ),
        ],
      ),
    );
  }
}

class _NotesEmptyState extends StatelessWidget {
  const _NotesEmptyState();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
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
    );
  }
}

class _NotesSearchControls extends StatelessWidget {
  const _NotesSearchControls({
    required this.runtime,
    required this.activeTab,
    required this.onTabSelected,
    required this.selectedTag,
    required this.onTagSelected,
    required this.onChanged,
    required this.onSubmitted,
  });
  final ProductRuntime runtime;
  final _NotesTab activeTab;
  final ValueChanged<_NotesTab> onTabSelected;
  final String? selectedTag;
  final ValueChanged<String?> onTagSelected;
  final ValueChanged<String> onChanged, onSubmitted;

  @override
  Widget build(BuildContext context) {
    final w = runtime.workspace, l = context.l10n;
    final tabs = <(_NotesTab, String)>[
      (_NotesTab.all, l.rdAll),
      (_NotesTab.pinned, l.rdPinnedTab),
      (_NotesTab.ideas, l.rdIdeasTab),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RdSearch(
          key: ValueKey('search-${w.selectedProjectId}'),
          value: w.query,
          label: l.rdSearch,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
        ),
        DecoratedBox(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.rd.line))),
          child: Row(
            spacing: 16,
            children: [
              for (final (tab, label) in tabs)
                InkWell(
                  key: ValueKey('notes-tab-${tab.name}'),
                  onTap: () {
                    onTabSelected(tab);
                    if (tab == _NotesTab.all) onTagSelected(null);
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: activeTab == tab && selectedTag == null ? context.rd.lime : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: RdText(
                      label,
                      size: 13.5,
                      weight: activeTab == tab ? FontWeight.w700 : FontWeight.w500,
                      color: activeTab == tab ? context.rd.text : context.rd.muted,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (runtime.tags.tags.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              spacing: 8,
              children: [
                for (final t in runtime.tags.tags)
                  RdChip(
                    t.label,
                    selected: selectedTag == t.id,
                    onPressed: () => onTagSelected(selectedTag == t.id ? null : t.id),
                  ),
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
    );
  }
}
