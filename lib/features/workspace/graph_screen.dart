import '../../core/widgets/smart_text.dart';
import '../../l10n/localizations.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/product_runtime.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../data/product/models.dart';
import 'notes_screen.dart' show rdNoteTitle;
import 'product_widgets.dart';
import 'note_graph.dart';

export 'note_graph.dart' show ProductNoteGraph;

class ProductGraphScreen extends ConsumerStatefulWidget {
  const ProductGraphScreen({super.key});
  @override
  ConsumerState<ProductGraphScreen> createState() => _ProductGraphScreenState();
}

enum _GraphFilter { all, linked, unlinked }

class _ProductGraphScreenState extends ConsumerState<ProductGraphScreen> {
  ProductRuntime? _runtime;
  String? _project;
  int _revision = -1;
  bool _coach = true;
  bool _dirty = true, _visible = false, _loadScheduled = false;
  _GraphFilter _filter = _GraphFilter.all;
  @override
  void initState() {
    super.initState();
    _runtime = ref.read(productRuntimeProvider);
    _project = _runtime!.workspace.selectedProjectId;
    _revision = _runtime!.workspace.knowledgeRevision;
    _runtime!.workspace.addListener(_changed);
    unawaited(_loadCoach());
  }

  Future<void> _loadCoach() async {
    final account = _runtime!.workspace.accountId;
    if (account == null) return;
    try {
      final record = await ref.read(productLocalUiProvider).read('account:$account');
      if (mounted && _runtime!.workspace.accountId == account) {
        setState(() => _coach = record['map_coach_seen'] != true);
      }
    } catch (_) {
      /* A presentation preference must not block the graph. */
    }
  }

  Future<void> _dismissCoach() async {
    setState(() => _coach = false);
    final account = _runtime!.workspace.accountId;
    if (account == null) return;
    try {
      await ref.read(productLocalUiProvider).update('account:$account', (r) => r['map_coach_seen'] = true);
    } catch (_) {
      /* Retain this dismissal on the current screen. */
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    if (_visible && _dirty) _scheduleLoad();
  }

  void _scheduleLoad() {
    if (_loadScheduled) return;
    _loadScheduled = true;
    scheduleMicrotask(() {
      _loadScheduled = false;
      if (!mounted || !_visible || !_dirty) return;
      _dirty = false;
      unawaited(_runtime!.workspace.loadGraph());
    });
  }

  void _changed() {
    final w = _runtime!.workspace;
    if (_project == w.selectedProjectId && _revision == w.knowledgeRevision) return;
    _project = w.selectedProjectId;
    _revision = w.knowledgeRevision;
    _dirty = true;
    if (_visible) _scheduleLoad();
  }

  @override
  void dispose() {
    _runtime?.workspace.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ProductView(
    listenTo: (r) => [r.workspace, r.tags, r.undo],
    builder: (context, r) {
      final w = r.workspace, l = context.l10n;
      final hidden = r.undo.hiddenIds;
      final allNodes = w.graph.nodes.where((n) => !hidden.contains(n.id)).toList();
      final contents = {for (final note in w.notes) note.id: note.content};
      final allIds = allNodes.map((n) => n.id).toSet();
      final allEdges = w.graph.edges.where((e) => allIds.contains(e.source) && allIds.contains(e.target)).toList();
      final connectedIds = allEdges.expand((e) => [e.source, e.target]).toSet();
      final nodes = switch (_filter) {
        _GraphFilter.linked => allNodes.where((n) => connectedIds.contains(n.id)).toList(),
        _GraphFilter.unlinked => allNodes.where((n) => !connectedIds.contains(n.id)).toList(),
        _GraphFilter.all => allNodes,
      };
      final ids = nodes.map((n) => n.id).toSet();
      final graph = KnowledgeGraph(
        nodes: nodes,
        edges: allEdges.where((e) => ids.contains(e.source) && ids.contains(e.target)).toList(),
      );
      return RdPage(
        title: l.rdMap,
        trailing: w.selected == null
            ? null
            : Semantics(
                button: true,
                label: l.projectsTitle,
                child: InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: () => context.push('/settings/projects'),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 38, maxWidth: 132),
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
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
                            size: 13,
                            weight: FontWeight.w500,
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
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: RdText(l.rdLinks(nodes.length, graph.edges.length), size: 12.5, color: context.rd.muted),
          ),
          if (_coach)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: context.rd.purpleSoft, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  Expanded(child: RdText(l.rdHint, size: 13)),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: context.rd.blue,
                      textStyle: RdTokens.style(context, size: 13),
                      minimumSize: const Size(44, 44),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _dismissCoach,
                    child: SmartText(l.rdOk),
                  ),
                ],
              ),
            ),
          if (w.failure != null) ProductFailureView(w.failure!, onRetry: w.retryWorkspace),
          if (w.graphFailure != null) ProductFailureView(w.graphFailure!, onRetry: w.loadGraph),
          if (allNodes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 8,
                  children: [
                    RdChip(
                      '${l.rdAll} (${allNodes.length})',
                      key: const ValueKey('graph-filter-all'),
                      small: true,
                      selected: _filter == _GraphFilter.all,
                      onPressed: () => setState(() => _filter = _GraphFilter.all),
                    ),
                    RdChip(
                      '${l.rdLinkedNodes} (${connectedIds.length})',
                      key: const ValueKey('graph-filter-linked'),
                      small: true,
                      selected: _filter == _GraphFilter.linked,
                      onPressed: () => setState(() => _filter = _GraphFilter.linked),
                    ),
                    RdChip(
                      '${l.rdUnlinkedNodes} (${allNodes.length - connectedIds.length})',
                      key: const ValueKey('graph-filter-unlinked'),
                      small: true,
                      selected: _filter == _GraphFilter.unlinked,
                      onPressed: () => setState(() => _filter = _GraphFilter.unlinked),
                    ),
                  ],
                ),
              ),
            ),
          if (w.graphLoading && allNodes.isEmpty)
            const RdCard(
              child: AspectRatio(aspectRatio: 1, child: Center(child: CircularProgressIndicator())),
            )
          else if (allNodes.isEmpty && w.graphFailure == null)
            RdCard(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: Column(
                  spacing: 14,
                  children: [
                    RdIcon('map', size: 36, color: context.rd.muted),
                    RdText(l.productNoCompletedNotesInThisProjectYet, size: 19, align: TextAlign.center),
                    RdButton(l.rdStart, onPressed: () => context.go('/add')),
                    RdButton(l.productReloadMap, primary: false, onPressed: w.graphLoading ? null : w.loadGraph),
                  ],
                ),
              ),
            )
          else if (nodes.isEmpty && allNodes.isNotEmpty)
            RdCard(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
                child: Column(
                  spacing: 10,
                  children: [
                    RdIcon('map', size: 30, color: context.rd.muted),
                    RdText(l.rdFl, color: context.rd.muted, align: TextAlign.center),
                    RdButton(l.rdWriteRelatedNote, full: false, onPressed: () => context.go('/add')),
                  ],
                ),
              ),
            )
          else if (nodes.isNotEmpty) ...[
            if (w.graphLoading) const LinearProgressIndicator(minHeight: 2),
            RepaintBoundary(
              child: ProductNoteGraph(
                key: ValueKey(w.selectedProjectId),
                graph: graph,
                categories: {for (final n in nodes) n.id: r.tags.forNote(n.id)},
                titles: {for (final n in nodes) n.id: rdNoteTitle(context, n.title, contents[n.id] ?? '')},
                snippets: {
                  for (final n in nodes)
                    if ((contents[n.id] ?? '').trim().isNotEmpty)
                      n.id: contents[n.id]!.trim().replaceAll(RegExp(r'\s+'), ' '),
                },
              ),
            ),
          ],
          if (allEdges.isEmpty && allNodes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 8),
              child: RdCard(
                margin: 0,
                padding: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    Row(
                      spacing: 10,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: context.rd.lime.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(Icons.hub_outlined, size: 19, color: context.rd.dark ? context.rd.limeBright : context.rd.lime),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              RdText(l.rdNoLinksHeading, size: 16.5, height: 1.3, weight: FontWeight.w600, serif: true),
                              RdText(l.rdFl, size: 13, color: context.rd.muted, height: 1.4),
                            ],
                          ),
                        ),
                      ],
                    ),
                    RdButton(
                      l.rdWriteRelatedNote,
                      key: const ValueKey('graph-write-related'),
                      onPressed: () => context.go('/add'),
                    ),
                  ],
                ),
              ),
            )
          else if (graph.edges.length < 3 && nodes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: RdText(l.rdFl, color: context.rd.muted, align: TextAlign.center),
            ),
        ],
      );
    },
  );
}
