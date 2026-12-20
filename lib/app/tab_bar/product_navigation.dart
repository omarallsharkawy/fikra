import 'package:flutter/material.dart';

import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../l10n/localizations.dart';

/// Stitch v2 Warm Editorial Paper / Espresso Ink docked bottom navigation bar.
/// Clean hairline top rule, 5 balanced slots, centered olive `+` capture button,
/// zero floating overhang so bottom CTAs (`Sign out`, `Write a related note`) never overlap.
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
    final height = ProductNavigation.barHeight(context);
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final activeAccent = c.dark ? c.limeBright : c.lime;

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
                  constraints: BoxConstraints(minWidth: 44, minHeight: height - 10),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: isSelected ? activeAccent.withValues(alpha: c.dark ? 0.16 : 0.12) : Colors.transparent,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: RdIcon(icon, size: 20, color: isSelected ? activeAccent : c.muted),
                      ),
                      const SizedBox(height: 2),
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

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.bg.withValues(alpha: 0.97),
          border: Border(top: BorderSide(color: c.line)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(8, 5, 8, 5 + safeBottom),
          child: SizedBox(
            height: height - 10,
            child: Row(
              key: const ValueKey('product-navigation'),
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                tab(1, 0, context.l10n.rdHome, 'home'),
                tab(2, 1, context.l10n.rdMap, 'map'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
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
                tab(3, 2, context.l10n.rdAsk, 'ask'),
                tab(4, 3, context.l10n.rdMe, 'me'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
