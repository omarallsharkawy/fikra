import 'package:flutter/material.dart';

import '../theme/redesign_tokens.dart';
import 'redesign_widgets.dart';

/// Smoothly sliding segmented control with 44px minimum touch targets.
class RdSegments<T> extends StatelessWidget {
  const RdSegments({super.key, required this.values, required this.selected, required this.onChanged});
  final Map<T, String> values;
  final T selected;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final entries = values.entries.toList(growable: false);
    final selectedIndex = entries.indexWhere((e) => e.key == selected).clamp(0, entries.length - 1);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final alignX = entries.length <= 1 ? 0.0 : -1.0 + 2.0 * (selectedIndex / (entries.length - 1));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Stack(
        children: [
          Positioned.fill(
            top: 4,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(color: context.rd.surface2, borderRadius: BorderRadius.circular(12)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(3),
            child: Stack(
              children: [
                Positioned.fill(
                  top: 4,
                  bottom: 4,
                  child: AnimatedAlign(
                    duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: AlignmentDirectional(alignX, 0),
                    child: FractionallySizedBox(
                      widthFactor: 1 / entries.length,
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: context.rd.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: context.rd.line),
                        ),
                      ),
                    ),
                  ),
                ),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final e in entries)
                        Expanded(
                          child: Semantics(
                            selected: e.key == selected,
                            button: true,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: onChanged == null ? null : () => onChanged!(e.key),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 44),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Center(
                                    child: RdText(
                                      e.value,
                                      size: 13,
                                      weight: e.key == selected ? FontWeight.w600 : FontWeight.w400,
                                      color: e.key == selected ? context.rd.text : context.rd.muted,
                                      align: TextAlign.center,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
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
