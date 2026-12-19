import 'package:flutter/material.dart';

import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import 'laptop_live_dictation_controller.dart';

/// Inline Gemini/Antigravity-style live transcript surface rendered right inside
/// the note Composer: confirmed words in primary ink, live trailing tail dimmed.
class LaptopLiveInlineView extends StatelessWidget {
  const LaptopLiveInlineView({
    super.key,
    required this.controller,
    required this.onStop,
    required this.onCancel,
  });

  final LaptopLiveDictationController controller;
  final VoidCallback onStop;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.phase == LaptopDictationPhase.idle) return const SizedBox.shrink();

    final fullPreview = '${c.committedText} ${c.tentativeText}'.trim();
    final hasArabic = RegExp(r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF]').hasMatch(fullPreview);
    final dir = fullPreview.isEmpty
        ? Directionality.of(context)
        : (hasArabic ? TextDirection.rtl : TextDirection.ltr);

    final statusLabel = switch (c.phase) {
      LaptopDictationPhase.connecting => 'Connecting to laptop STT...',
      LaptopDictationPhase.listening =>
        c.deviceBadge.isEmpty ? 'Live · Cohere Nano' : 'Live · ${c.deviceBadge}',
      LaptopDictationPhase.refining =>
        c.chunkTotal > 0
            ? 'Refining with Cohere 2B (${c.chunkDone}/${c.chunkTotal})'
            : 'Refining with Cohere 2B...',
      LaptopDictationPhase.uploading =>
        c.chunkTotal > 0
            ? 'Transcribing audio (${c.chunkDone}/${c.chunkTotal})'
            : 'Uploading & chunking audio...',
      LaptopDictationPhase.error => c.errorMessage ?? 'Local STT error',
      LaptopDictationPhase.idle => '',
    };

    final wordCount = fullPreview.isEmpty ? 0 : fullPreview.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    final showProgress =
        c.phase == LaptopDictationPhase.refining || c.phase == LaptopDictationPhase.uploading;

    return RdCard(
      ai: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            spacing: 8,
            children: [
              Icon(
                c.phase == LaptopDictationPhase.error ? Icons.error_outline : Icons.graphic_eq,
                size: 16,
                color: c.phase == LaptopDictationPhase.error ? context.rd.red : context.rd.purple,
              ),
              Expanded(
                child: RdText(
                  statusLabel,
                  size: 12,
                  weight: FontWeight.w600,
                  color: c.phase == LaptopDictationPhase.error ? context.rd.red : context.rd.purple,
                ),
              ),
              if (wordCount > 0) RdChip('$wordCount w', small: true),
              if (c.phase == LaptopDictationPhase.listening)
                RdButton('Stop', key: const ValueKey('laptop-stt-stop'), full: false, onPressed: onStop),
              TextButton(
                key: const ValueKey('laptop-stt-cancel'),
                onPressed: onCancel,
                child: RdText(
                  c.phase == LaptopDictationPhase.error ? 'Dismiss' : 'Cancel',
                  size: 12,
                  color: context.rd.muted,
                ),
              ),
            ],
          ),
          if (showProgress)
            LinearProgressIndicator(
              value: c.chunkTotal > 0 ? (c.chunkDone / c.chunkTotal).clamp(0.0, 1.0) : null,
              color: context.rd.purple,
              backgroundColor: context.rd.surface2,
            ),
          if (fullPreview.isNotEmpty)
            Directionality(
              textDirection: dir,
              child: RichText(
                key: const ValueKey('laptop-stt-inline-preview'),
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.55,
                    fontFamily: Theme.of(context).textTheme.bodyLarge?.fontFamily,
                  ),
                  children: [
                    if (c.committedText.isNotEmpty)
                      TextSpan(
                        text: c.tentativeText.isEmpty ? c.committedText : '${c.committedText} ',
                        style: TextStyle(color: context.rd.text),
                      ),
                    if (c.tentativeText.isNotEmpty)
                      TextSpan(
                        text: c.tentativeText,
                        style: TextStyle(color: context.rd.muted),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
