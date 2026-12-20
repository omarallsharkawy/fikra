import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../data/product/models.dart';
import '../../l10n/localizations.dart';
import 'force_layout.dart';
import 'local_tags_controller.dart';

Color graphTagColor(BuildContext context, int? index) => switch (index) {
  0 => context.rd.purple,
  1 || 3 => context.rd.blue,
  2 => context.rd.orange,
  _ => context.rd.muted,
};

/// Forces determine geometry. Only repository nodes/edges become visible.
class ProductNoteGraph extends StatefulWidget {
  const ProductNoteGraph({
    super.key,
    required this.graph,
    this.categories = const {},
    this.titles = const {},
    this.snippets = const {},
    this.onInteractingChanged,
  });
  final KnowledgeGraph graph;
  final Map<String, List<LocalTag>> categories;
  final Map<String, String> titles;
  final Map<String, String> snippets;
  final ValueChanged<bool>? onInteractingChanged;
  @override
  State<ProductNoteGraph> createState() => _ProductNoteGraphState();
}

/// Accepts eagerly on two-finger pinch so outer scroll views never steal diagonal zoom gestures.
class _MapScaleGestureRecognizer extends ScaleGestureRecognizer {
  _MapScaleGestureRecognizer();
  final Set<int> _activePointers = {};

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    super.addAllowedPointer(event);
    if (_activePointers.length >= 2) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _activePointers.remove(event.pointer);
    }
    super.handleEvent(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _activePointers.clear();
    super.didStopTrackingLastPointer(pointer);
  }
}

/// Isolates per-node drag and viewport pan/zoom updates from widget-tree rebuilds.
class _GraphMotion extends ChangeNotifier {
  final Map<String, ValueNotifier<Offset>> nodes = {};
  final ValueNotifier<int> viewportTick = ValueNotifier<int>(0);
  double scale = 1;
  Offset translation = Offset.zero;

  Offset screen(Offset p) => p * scale + translation;
  Offset world(Offset p) => (p - translation) / scale;
  Offset? worldOf(String id) => nodes[id]?.value;

  void syncPositions(Map<String, Offset> next) {
    final removed = nodes.keys.where((k) => !next.containsKey(k)).toList();
    for (final k in removed) {
      nodes.remove(k)?.dispose();
    }
    for (final entry in next.entries) {
      final existing = nodes[entry.key];
      if (existing != null) {
        existing.value = entry.value;
      } else {
        nodes[entry.key] = ValueNotifier<Offset>(entry.value);
      }
    }
    notifyListeners();
  }

  void moveNode(String id, Offset worldPosition) {
    final notifier = nodes[id];
    if (notifier == null || notifier.value == worldPosition) return;
    notifier.value = worldPosition;
    notifyListeners();
  }

  void setViewport(double nextScale, Offset nextTranslation) {
    if (scale == nextScale && translation == nextTranslation) return;
    scale = nextScale;
    translation = nextTranslation;
    viewportTick.value++;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final notifier in nodes.values) {
      notifier.dispose();
    }
    nodes.clear();
    viewportTick.dispose();
    super.dispose();
  }
}

class _ProductNoteGraphState extends State<ProductNoteGraph> {
  final _motion = _GraphMotion();
  Map<String, Offset> _positions = {};
  Map<String, int> _degree = {};
  Set<String> _fixed = {};
  Size _viewport = Size.zero;
  String? _selected, _dragging;
  String _fingerprint = '';
  int _ticket = 0;
  bool _layingOut = true, _layoutFailed = false;
  double _startScale = 1;
  double _gestureBase = 1;
  int _gesturePointers = 0;
  String? _pressedNode;
  final _pointerPositions = <int, Offset>{};
  bool _interacting = false;
  Offset _dragOffset = Offset.zero;
  Offset _anchor = Offset.zero;

  void _setInteracting(bool active) {
    if (_interacting == active) return;
    _interacting = active;
    widget.onInteractingChanged?.call(active);
  }
  String _title(KnowledgeGraphNode n) => widget.titles[n.id] ?? n.title ?? context.l10n.rdUntitled;

  Map<String, int> _computeDegree() {
    final d = {for (final n in widget.graph.nodes) n.id: 0};
    for (final e in widget.graph.edges) {
      if (d.containsKey(e.source) && d.containsKey(e.target)) {
        d[e.source] = d[e.source]! + 1;
        d[e.target] = d[e.target]! + 1;
      }
    }
    return d;
  }

  @override
  void initState() {
    super.initState();
    _degree = _computeDegree();
    _layout();
  }

  @override
  void didUpdateWidget(ProductNoteGraph old) {
    super.didUpdateWidget(old);
    if (!identical(old.graph, widget.graph)) _degree = _computeDegree();
    _layout();
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  void _layout({bool dragged = false}) {
    final ids = widget.graph.nodes.map((n) => n.id).toList()..sort();
    final edges = widget.graph.edges.map((e) => (e.source, e.target)).toList();
    final sortedEdges = edges.map((e) => '${e.$1}:${e.$2}').toList()..sort();
    final fingerprint = '${ids.join(',')}|${sortedEdges.join(',')}';
    if (!dragged && _fingerprint == fingerprint) return;
    _fingerprint = fingerprint;
    _fixed = _fixed.intersection(ids.toSet());
    final input = ForceLayoutInput(ids, edges, previous: _positions, fixed: _fixed), ticket = ++_ticket;
    _layoutFailed = false;
    if (ids.length <= 25) {
      _positions = forceGraphLayout(input);
      _motion.syncPositions(_positions);
      _layingOut = false;
      if (!dragged) _fit();
    } else {
      _layingOut = true;
      unawaited(
        compute(forceGraphLayout, input)
            .then((result) {
              if (!mounted || ticket != _ticket) return;
              setState(() {
                _positions = result;
                _motion.syncPositions(_positions);
                _layingOut = false;
                if (!dragged) {
                  _fit();
                }
              });
            })
            .catchError((Object _) {
              if (mounted && ticket == _ticket) {
                setState(() {
                  _layingOut = false;
                  _layoutFailed = true;
                });
              }
            }),
      );
    }
    if (_selected != null && !ids.contains(_selected)) _selected = null;
  }

  void _fit() {
    if (_viewport.isEmpty || _positions.isEmpty) return;
    Rect extent(MapEntry<String, Offset> entry) {
      final p = entry.value, radius = (9 + (_degree[entry.key] ?? 0) * 6).clamp(9, 45);
      return Rect.fromLTRB(p.dx - 65, p.dy - radius - 8, p.dx + 65, p.dy + radius + 28);
    }

    var bounds = extent(_positions.entries.first);
    for (final p in _positions.entries.skip(1)) {
      bounds = bounds.expandToInclude(extent(p));
    }
    final nextScale = math.min(_viewport.width / bounds.width, _viewport.height / bounds.height).clamp(.2, 1.15);
    final nextTranslation = _viewport.center(Offset.zero) - bounds.center * nextScale;
    _motion.setViewport(nextScale, nextTranslation);
  }

  void _zoom(double factor) {
    if (_viewport.isEmpty) return;
    final world = _motion.world(_viewport.center(Offset.zero));
    final nextScale = (_motion.scale * factor).clamp(.2, 3.0);
    final nextTranslation = _viewport.center(Offset.zero) - world * nextScale;
    _motion.setViewport(nextScale, nextTranslation);
  }

  String? _hit(Offset point) {
    final candidates = _positions.entries.toList()
      ..sort(
        (a, b) => (_motion.screen(a.value) - point).distanceSquared.compareTo(
          (_motion.screen(b.value) - point).distanceSquared,
        ),
      );
    final first = candidates.firstOrNull;
    if (first == null) return null;
    final radius = math.max(22.0, (9 + (_degree[first.key] ?? 0) * 6).clamp(9, 45) * _motion.scale);
    return (_motion.screen(first.value) - point).distance <= radius ? first.key : null;
  }

  Future<void> _controls() async => rdSheet<void>(
    context,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        RdButton(context.l10n.productZoomIn, primary: false, onPressed: () => _zoom(1.2)),
        RdButton(context.l10n.uiZoomOut, primary: false, onPressed: () => _zoom(1 / 1.2)),
        RdButton(
          context.l10n.uiFitIdeas,
          onPressed: () {
            _fit();
            Navigator.of(context, rootNavigator: true).pop();
          },
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final selected = widget.graph.nodes.where((n) => n.id == _selected).firstOrNull;
    final neighbors = widget.graph.edges
        .where((e) => e.source == _selected || e.target == _selected)
        .expand((e) => [e.source, e.target])
        .toSet();
    final tags = <String, LocalTag>{
      for (final values in widget.categories.values)
        for (final tag in values) tag.id: tag,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: context.rd.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: context.rd.line),
            ),
            child: Column(
              children: [
                AspectRatio(
                  aspectRatio: 0.96,
                  child: LayoutBuilder(
                  builder: (context, box) {
                    final size = Size(box.maxWidth, box.maxHeight);
                    if (_viewport != size) {
                      _viewport = size;
                      _fit();
                    }
                    return Stack(
                      children: [
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(painter: _DotGridPainter(context.rd.dotGrid)),
                          ),
                        ),
                        Positioned.fill(
                          child: MediaQuery(
                            data: MediaQuery.of(
                              context,
                            ).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 8)),
                            child: Semantics(
                              label: context.l10n.rdMap,
                              customSemanticsActions: {
                                CustomSemanticsAction(label: context.l10n.productZoomIn): () => _zoom(1.2),
                                CustomSemanticsAction(label: context.l10n.uiZoomOut): () => _zoom(1 / 1.2),
                                CustomSemanticsAction(label: context.l10n.uiFitIdeas): _fit,
                              },
                              child: Listener(
                                onPointerDown: (event) {
                                  _pointerPositions[event.pointer] = event.localPosition;
                                  _setInteracting(true);
                                  if (_pointerPositions.length == 1) {
                                    _pressedNode = _hit(event.localPosition);
                                  } else {
                                    _pressedNode = null;
                                    _dragging = null;
                                  }
                                },
                                onPointerMove: (event) => _pointerPositions[event.pointer] = event.localPosition,
                                onPointerUp: (event) {
                                  _pointerPositions.remove(event.pointer);
                                  if (_pointerPositions.isEmpty) _setInteracting(false);
                                },
                                onPointerCancel: (event) {
                                  _pointerPositions.remove(event.pointer);
                                  if (_pointerPositions.isEmpty) _setInteracting(false);
                                },
                                child: RawGestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  gestures: <Type, GestureRecognizerFactory>{
                                    _MapScaleGestureRecognizer:
                                        GestureRecognizerFactoryWithHandlers<_MapScaleGestureRecognizer>(
                                          () => _MapScaleGestureRecognizer(),
                                          (instance) {
                                            instance
                                              ..dragStartBehavior = DragStartBehavior.down
                                              ..onStart = (d) {
                                                _startScale = _motion.scale;
                                                _gestureBase = 1.0;
                                                _gesturePointers = d.pointerCount;
                                                _anchor = _motion.world(d.localFocalPoint);
                                                _dragging = d.pointerCount == 1 ? _pressedNode : null;
                                                _dragOffset =
                                                    _dragging == null ? Offset.zero : _positions[_dragging!]! - _anchor;
                                              }
                                              ..onUpdate = (d) {
                                                if (_gesturePointers != d.pointerCount) {
                                                  _gesturePointers = d.pointerCount;
                                                  _gestureBase = d.scale == 0 ? 1.0 : d.scale;
                                                  _startScale = _motion.scale;
                                                  _anchor = _motion.world(d.localFocalPoint);
                                                  _dragging = null;
                                                  return;
                                                }
                                                if (_dragging != null && d.pointerCount == 1) {
                                                  final next = _motion.world(d.localFocalPoint) + _dragOffset;
                                                  _positions[_dragging!] = next;
                                                  _motion.moveNode(_dragging!, next);
                                                } else if (d.pointerCount == 1) {
                                                  final nextTranslation = d.localFocalPoint - _anchor * _startScale;
                                                  _motion.setViewport(_startScale, nextTranslation);
                                                } else {
                                                  _dragging = null;
                                                  final safeBase = _gestureBase == 0 ? 1.0 : _gestureBase;
                                                  final nextScale = (_startScale * (d.scale / safeBase)).clamp(0.25, 3.0);
                                                  final nextTranslation = d.localFocalPoint - _anchor * nextScale;
                                                  _motion.setViewport(nextScale, nextTranslation);
                                                }
                                              }
                                              ..onEnd = (_) {
                                                _gesturePointers = 0;
                                                if (_dragging != null) {
                                                  _fixed.add(_dragging!);
                                                  _dragging = null;
                                                  _layout(dragged: true);
                                                }
                                              };
                                          },
                                        ),
                                    LongPressGestureRecognizer:
                                        GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                                          () => LongPressGestureRecognizer(),
                                          (instance) {
                                            instance.onLongPress = _controls;
                                          },
                                        ),
                                  },
                                  child: ClipRect(
                                    child: RepaintBoundary(
                                      child: Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Positioned.fill(
                                            child: RepaintBoundary(
                                              child: CustomPaint(
                                                painter: _EdgesPainter(
                                                  widget.graph.edges,
                                                  _motion,
                                                  context.rd.edgeLine,
                                                  context.rd.limeBright,
                                                  _selected,
                                                ),
                                              ),
                                            ),
                                          ),
                                          if (_layingOut) const Center(child: CircularProgressIndicator()),
                                          if (_layoutFailed)
                                            Center(
                                              child: RdButton(
                                                context.l10n.retry,
                                                onPressed: () => setState(() {
                                                  _fingerprint = '';
                                                  _layout();
                                                }),
                                              ),
                                            ),
                                          for (final note in widget.graph.nodes)
                                            if (_motion.nodes[note.id] != null)
                                              _node(
                                                note,
                                                _degree[note.id] ?? 0,
                                                _selected != null &&
                                                    note.id != _selected &&
                                                    !neighbors.contains(note.id),
                                              ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        PositionedDirectional(
                          end: 8,
                          bottom: 8,
                          child: Material(
                            key: const ValueKey('graph-controls'),
                            color: context.rd.surface.withValues(alpha: .88),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(color: context.rd.line),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                RdIconButton(
                                  'plus',
                                  key: const ValueKey('graph-zoom-in'),
                                  label: context.l10n.productZoomIn,
                                  onPressed: () => _zoom(1.2),
                                ),
                                RdIconButton(
                                  'minus',
                                  key: const ValueKey('graph-zoom-out'),
                                  label: context.l10n.uiZoomOut,
                                  onPressed: () => _zoom(1 / 1.2),
                                ),
                                RdIconButton(
                                  'fit',
                                  key: const ValueKey('graph-fit'),
                                  label: context.l10n.uiFitIdeas,
                                  onPressed: _fit,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 6,
              children: [
                RdText(context.l10n.rdMapLegend, size: 11.5, color: context.rd.muted),
                for (final tag in tags.values) _Legend(tag),
              ],
            ),
          ),
        ),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero).animate(animation),
              child: child,
            ),
          ),
          child: selected == null
              ? const SizedBox.shrink(key: ValueKey('map-preview-empty'))
              : RdCard(
                  key: ValueKey('map-preview-${selected.id}'),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 5,
                          children: [
                            RdText(_title(selected), size: 17.5, height: 1.3, weight: FontWeight.w600, serif: true),
                            if ((widget.snippets[selected.id] ?? '').isNotEmpty)
                              RdText(
                                widget.snippets[selected.id]!,
                                size: 13,
                                color: context.rd.muted,
                                lines: 2,
                              ),
                            Row(
                              spacing: 6,
                              children: [
                                RdChip(
                                  (_degree[selected.id] ?? 0) == 0
                                      ? 'No links yet'
                                      : '${_degree[selected.id]} links',
                                  small: true,
                                ),
                                for (final tag in (widget.categories[selected.id] ?? const []).take(2))
                                  RdChip(tag.label, small: true),
                              ],
                            ),
                          ],
                        ),
                      ),
                      RdButton(context.l10n.rdOpen, full: false, onPressed: () => context.push('/note/${selected.id}')),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _node(KnowledgeGraphNode note, int degree, bool dimmed) {
    final notifier = _motion.nodes[note.id]!;
    final title = _title(note), chars = title.characters;
    final label = chars.length > 18 ? '${chars.take(17)}…' : title;
    final isSelected = _selected == note.id;
    final alpha = dimmed ? .28 : 1.0;
    final baseColor = graphTagColor(context, widget.categories[note.id]?.firstOrNull?.color);
    final pillBg = isSelected
        ? context.rd.lime.withValues(alpha: context.rd.dark ? 0.22 : 0.14)
        : context.rd.surface.withValues(alpha: alpha);
    final borderColor = isSelected
        ? context.rd.limeBright
        : (degree > 0 ? baseColor.withValues(alpha: alpha * 0.55) : context.rd.line.withValues(alpha: alpha));
    final textColor = context.rd.text.withValues(alpha: degree == 0 && !isSelected && !dimmed ? 0.88 : alpha);
    return Positioned(
      left: 0,
      top: 0,
      child: ListenableBuilder(
        listenable: Listenable.merge([notifier, _motion.viewportTick]),
        builder: (context, _) {
          final scale = _motion.scale;
          final point = _motion.screen(notifier.value);
          final pillW = math.max(88.0, (116.0 + degree * 6).clamp(116.0, 168.0) * scale);
          final pillH = math.max(44.0, 38.0 * scale);
          return Transform.translate(
            offset: Offset(point.dx - pillW / 2, point.dy - pillH / 2),
            child: RepaintBoundary(
              child: SizedBox(
                width: pillW,
                height: pillH,
                child: Semantics(
                  label: title,
                  button: true,
                  selected: isSelected,
                  onTap: () => setState(() => _selected = _selected == note.id ? null : note.id),
                  excludeSemantics: true,
                  child: GestureDetector(
                    key: ValueKey('graph-node-${note.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _selected = _selected == note.id ? null : note.id),
                    onPanUpdate: (event) {
                      final next = _positions[note.id]! + event.delta / _motion.scale;
                      _positions[note.id] = next;
                      _motion.moveNode(note.id, next);
                    },
                    onPanEnd: (_) {
                      _fixed.add(note.id);
                      _layout(dragged: true);
                    },
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        constraints: BoxConstraints(maxWidth: pillW, minHeight: 34),
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(
                          color: pillBg,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: borderColor, width: isSelected ? 2 : 1),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: (isSelected ? context.rd.limeBright : baseColor).withValues(alpha: alpha),
                              ),
                            ),
                            Flexible(
                              child: RdText(
                                label,
                                size: (12 * scale).clamp(10.5, 13.5),
                                weight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                height: 1.25,
                                lines: 1,
                                color: textColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.tag);
  final LocalTag tag;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 24),
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      color: context.rd.surface2,
      border: Border.all(color: context.rd.line),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: graphTagColor(context, tag.color)),
        ),
        RdText(tag.label, size: 12),
      ],
    ),
  );
}

class _EdgesPainter extends CustomPainter {
  _EdgesPainter(this.edges, this.motion, this.color, this.activeColor, this.selected) : super(repaint: motion);
  final List<GraphRelationship> edges;
  final _GraphMotion motion;
  final Color color;
  final Color activeColor;
  final String? selected;
  @override
  void paint(Canvas canvas, Size size) {
    final normalPaint = Paint()
      ..strokeWidth = 1.6
      ..color = color;
    final activePaint = Paint()
      ..strokeWidth = 2.2
      ..color = activeColor.withValues(alpha: .78);
    final dimmedPaint = Paint()
      ..strokeWidth = 1.2
      ..color = color.withValues(alpha: .2);
    for (final e in edges) {
      final aWorld = motion.worldOf(e.source), bWorld = motion.worldOf(e.target);
      if (aWorld == null || bWorld == null) continue;
      final isHighlighted = selected != null && (e.source == selected || e.target == selected);
      final isDimmed = selected != null && !isHighlighted;
      canvas.drawLine(
        motion.screen(aWorld),
        motion.screen(bWorld),
        isHighlighted ? activePaint : (isDimmed ? dimmedPaint : normalPaint),
      );
    }
  }

  @override
  bool shouldRepaint(_EdgesPainter old) =>
      old.motion != motion ||
      old.edges != edges ||
      old.color != color ||
      old.activeColor != activeColor ||
      old.selected != selected;
}

class _DotGridPainter extends CustomPainter {
  const _DotGridPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const step = 20.0;
    for (double y = 12; y < size.height; y += step) {
      for (double x = 12; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.15, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridPainter old) => old.color != color;
}
