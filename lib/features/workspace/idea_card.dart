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
  });
  final String title, content;
  final VoidCallback onOpen;
  final List<LocalTag> tags;
  final DateTime? createdAt;
  final bool processing;
  final bool favorite;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final metaParts = <String>[
      if (createdAt != null)
        DateUtils.isSameDay(createdAt!.toLocal(), DateTime.now())
            ? Fmt.time(l, createdAt!.toLocal())
            : Fmt.date(l, createdAt!.toLocal()),
      if (favorite) l.rdPinnedTab,
      for (final t in tags.take(2)) t.label,
    ];
    return RdCard(
      onTap: onOpen,
      padding: 11,
      margin: 7,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 6,
            children: [
              if (favorite) Icon(Icons.push_pin_rounded, size: 15, color: context.rd.lime),
              Expanded(child: RdText(title, size: 15, weight: FontWeight.w600, lines: 1)),
              if (processing) ProcessingDot(label: l.rdProc),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 5),
            child: RdText(content, size: 13.5, color: context.rd.muted, lines: 2, height: 1.42),
          ),
          if (metaParts.isNotEmpty)
            RdText(
              metaParts.join(' · '),
              size: 11.5,
              color: context.rd.muted,
              lines: 1,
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
