import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../l10n/localizations.dart';
import 'local_tags_controller.dart';

class ProductIdeaCard extends StatelessWidget {
  const ProductIdeaCard({
    super.key,
    required this.title,
    required this.content,
    required this.onOpen,
    this.tags = const [],
    this.createdAt,
    this.processing = false,
    this.favorite = false,
    this.audioCount = 0,
  });
  final String title, content;
  final VoidCallback onOpen;
  final List<LocalTag> tags;
  final DateTime? createdAt;
  final bool processing;
  final bool favorite;
  final int audioCount;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = context.rd;
    final dateLabel = createdAt == null
        ? null
        : DateUtils.isSameDay(createdAt!.toLocal(), DateTime.now())
            ? Fmt.time(l, createdAt!.toLocal())
            : Fmt.date(l, createdAt!.toLocal());
    return RdCard(
      onTap: onOpen,
      padding: 14,
      margin: 9,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 6,
            children: [
              if (favorite) Icon(Icons.push_pin_rounded, size: 15, color: c.dark ? c.limeBright : c.lime),
              Expanded(
                child: RdText(
                  title,
                  size: 17.5,
                  height: 1.32,
                  weight: FontWeight.w600,
                  serif: true,
                  lines: 1,
                ),
              ),
              if (processing)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    ProcessingDot(label: l.rdProc),
                    RdText(l.rdProc, size: 11, weight: FontWeight.w600, color: c.purple),
                  ],
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 5, bottom: 9),
            child: RdText(content, size: 13.8, color: c.muted, lines: 2, height: 1.48),
          ),
          if (dateLabel != null || tags.isNotEmpty || audioCount > 0)
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (dateLabel != null)
                  RdText(dateLabel, size: 11.5, color: c.muted, lines: 1),
                if (audioCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: (c.dark ? c.limeBright : c.lime).withValues(alpha: c.dark ? 0.14 : 0.10),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: (c.dark ? c.limeBright : c.lime).withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 3,
                      children: [
                        Icon(Icons.mic_rounded, size: 11.5, color: c.dark ? c.limeBright : c.lime),
                        RdText(
                          audioCount > 1 ? '$audioCount ${l.rdAudio}' : l.rdAudio,
                          size: 11,
                          weight: FontWeight.w600,
                          color: c.dark ? c.limeBright : c.lime,
                          height: 1.25,
                          lines: 1,
                        ),
                      ],
                    ),
                  ),
                for (final t in tags.take(2))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: c.surface2,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: c.line),
                    ),
                    child: RdText(t.label, size: 11, color: c.muted, height: 1.25, lines: 1),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class ProcessingDot extends StatefulWidget {
  const ProcessingDot({super.key, required this.label});
  final String label;
  @override
  State<ProcessingDot> createState() => _ProcessingDotState();
}

class _ProcessingDotState extends State<ProcessingDot> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  late final _opacity = Tween<double>(
    begin: 1,
    end: .25,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: FadeTransition(
      opacity: _opacity,
      child: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(color: context.rd.purple, shape: BoxShape.circle),
      ),
    ),
  );
}
