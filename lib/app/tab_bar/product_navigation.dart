import 'package:flutter/material.dart';

import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../l10n/localizations.dart';

/// Stitch v2 Warm Editorial Paper / Espresso Ink 100% opaque docked bottom bar
/// with a smooth sliding olive highlight pill and centered inline `+` button.
class ProductNavigation extends StatefulWidget {
  const ProductNavigation({super.key, required this.branch, required this.onSelect, this.hidden = false});
  final int branch;
  final bool hidden;
  final void Function(int branch, bool reselect) onSelect;

  static double barHeight(BuildContext c) {
    final scale = MediaQuery.textScalerOf(c).scale(1);
    return scale <= 1 ? 66 : (44 + 24 * scale).clamp(66.0, 92.0);
  }

  @override
  State<ProductNavigation> createState() => _ProductNavigationState();
}

class _ProductNavigationState extends State<ProductNavigation> {
  int? _pressed;

  @override
  Widget build(BuildContext context) {
    if (widget.hidden) return const SizedBox.shrink();
    final c = context.rd;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final motion = reduced ? Duration.zero : const Duration(milliseconds: 320);
    final height = ProductNavigation.barHeight(context);
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final activeAccent = c.dark ? c.limeBright : c.lime;
    final innerH = height - 10;

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.bg,
          border: Border(top: BorderSide(color: c.line)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(8, 5, 8, 5 + safeBottom),
          child: SizedBox(
            height: innerH,
            child: LayoutBuilder(
              builder: (context, box) {
                const centerSlot = 58.0;
                final tabWidth = (box.maxWidth - centerSlot) / 4;
                final selected = switch (widget.branch) {
                  1 => 0,
                  2 => 1,
                  3 => 3,
                  4 => 4,
                  _ => -1,
                };
                double offsetFor(int index) =>
                    index < 2 ? index * tabWidth : 2 * tabWidth + centerSlot + (index - 3) * tabWidth;
                final pillStart = selected < 0 ? 0.0 : offsetFor(selected) + 6;
                final pillW = (tabWidth - 12).clamp(24.0, 88.0);

                Widget tab(int id, int index, String label, String icon) {
                  final isSelected = widget.branch == id;
                  return Expanded(
                    child: Semantics(
                      selected: isSelected,
                      button: true,
                      label: label,
                      excludeSemantics: true,
                      onTap: () => widget.onSelect(id, isSelected),
                      child: Tooltip(
                        message: label,
                        child: InkWell(
                          key: ValueKey('nav-$index'),
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => widget.onSelect(id, isSelected),
                          onTapDown: (_) => setState(() => _pressed = id),
                          onTapCancel: () => setState(() => _pressed = null),
                          onTapUp: (_) => setState(() => _pressed = null),
                          child: AnimatedScale(
                            scale: _pressed == id ? 0.93 : 1,
                            duration: reduced ? Duration.zero : const Duration(milliseconds: 140),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minWidth: 44, minHeight: innerH),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  RdIcon(icon, size: 20, color: isSelected ? activeAccent : c.muted),
                                  const SizedBox(height: 3),
                                  RdText(
                                    label,
                                    size: 11,
                                    height: 1.15,
                                    weight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                    color: isSelected ? activeAccent : c.muted,
                                    align: TextAlign.center,
                                    lines: 1,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }

                return Stack(
                  children: [
                    if (selected >= 0)
                      AnimatedPositionedDirectional(
                        duration: motion,
                        curve: const Cubic(.2, .9, .2, 1),
                        start: pillStart,
                        top: 4,
                        width: pillW,
                        height: (innerH - 8).clamp(32.0, 76.0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: activeAccent.withValues(alpha: c.dark ? 0.14 : 0.10),
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    Row(
                      key: const ValueKey('product-navigation'),
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        tab(1, 0, context.l10n.rdHome, 'home'),
                        tab(2, 1, context.l10n.rdMap, 'map'),
                        SizedBox(
                          width: centerSlot,
                          child: Center(
                            child: AnimatedScale(
                              scale: _pressed == 0 ? 0.92 : 1,
                              duration: reduced ? Duration.zero : const Duration(milliseconds: 140),
                              child: Material(
                                color: c.lime,
                                shape: const CircleBorder(),
                                elevation: 0,
                                child: InkWell(
                                  key: const ValueKey('nav-add'),
                                  customBorder: const CircleBorder(),
                                  onTap: () => widget.onSelect(0, widget.branch == 0),
                                  onTapDown: (_) => setState(() => _pressed = 0),
                                  onTapUp: (_) => setState(() => _pressed = null),
                                  onTapCancel: () => setState(() => _pressed = null),
                                  child: SizedBox.square(
                                    dimension: 46,
                                    child: Semantics(
                                      button: true,
                                      label: context.l10n.rdStart,
                                      child: Center(child: RdIcon('plus', size: 22, color: c.onLime)),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        tab(3, 2, context.l10n.rdAsk, 'ask'),
                        tab(4, 3, context.l10n.rdMe, 'me'),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
