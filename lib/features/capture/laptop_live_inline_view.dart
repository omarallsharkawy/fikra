import 'package:flutter/material.dart';

import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../l10n/localizations.dart';
import 'laptop_live_dictation_controller.dart';

/// Inline Gemini/Antigravity-style live transcript surface rendered right inside
/// the note Composer: confirmed words in primary ink, live trailing tail dimmed.
class LaptopLiveInlineView extends StatelessWidget {
  const LaptopLiveInlineView({
    super.key,
    required this.controller,
    required this.onStop,
    required this.onCancel,
    this.onKeepUnsaved,
  });

  final LaptopLiveDictationController controller;
  final VoidCallback onStop;
  final VoidCallback onCancel;
  final VoidCallback? onKeepUnsaved;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.phase == LaptopDictationPhase.idle) return const SizedBox.shrink();

    final fullPreview = c.fullPreviewText;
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
    final accent = c.phase == LaptopDictationPhase.error ? context.rd.red : context.rd.purple;

    final reduced = MediaQuery.disableAnimationsOf(context);
    final Widget content = c.minimized
        ? Padding(
            key: const ValueKey('laptop-stt-minimized'),
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: context.rd.surface2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: accent.withValues(alpha: .5)),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 6, 6),
                child: Row(
                  spacing: 8,
                  children: [
                    Icon(c.phase == LaptopDictationPhase.error ? Icons.error_outline : Icons.graphic_eq, size: 16, color: accent),
                    Expanded(
                      child: RdText(
                        wordCount > 0 ? '$statusLabel · $wordCount w' : statusLabel,
                        size: 12,
                        weight: FontWeight.w600,
                        color: accent,
                        lines: 1,
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('laptop-stt-expand'),
                      onPressed: c.toggleMinimized,
                      child: RdText(context.l10n.rdShow, size: 12, weight: FontWeight.w600),
                    ),
                    if (c.phase == LaptopDictationPhase.listening)
                      RdButton('Stop', key: const ValueKey('laptop-stt-stop'), full: false, onPressed: onStop),
                  ],
                ),
              ),
            ),
          )
        : RdCard(
            key: const ValueKey('laptop-stt-expanded'),
            ai: true,
            padding: c.phase == LaptopDictationPhase.error ? 11 : 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: c.phase == LaptopDictationPhase.error ? 6 : 8,
        children: [
          Row(
            crossAxisAlignment: c.phase == LaptopDictationPhase.error
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            spacing: 6,
            children: [
              Padding(
                padding: EdgeInsets.only(top: c.phase == LaptopDictationPhase.error ? 2 : 0),
                child: Icon(
                  c.phase == LaptopDictationPhase.error ? Icons.error_outline : Icons.graphic_eq,
                  size: 16,
                  color: accent,
                ),
              ),
              Expanded(
                child: RdText(
                  statusLabel,
                  size: 12.5,
                  height: 1.38,
                  weight: FontWeight.w600,
                  color: accent,
                  lines: c.phase == LaptopDictationPhase.error ? 4 : 1,
                ),
              ),
              if (wordCount > 0) RdChip('$wordCount w', small: true),
              if (c.phase != LaptopDictationPhase.error)
                IconButton(
                  key: const ValueKey('laptop-stt-hide'),
                  tooltip: 'Hide',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                  onPressed: c.toggleMinimized,
                  icon: Icon(Icons.visibility_off_outlined, size: 16, color: context.rd.muted),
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
          Row(
            spacing: 8,
            children: [
              if (c.phase == LaptopDictationPhase.error && fullPreview.isNotEmpty && onKeepUnsaved != null)
                RdButton('Save to draft', key: const ValueKey('laptop-stt-keep'), primary: false, full: false, onPressed: onKeepUnsaved),
              const Spacer(),
              if (c.phase == LaptopDictationPhase.listening)
                RdButton('Stop', key: const ValueKey('laptop-stt-stop'), full: false, onPressed: onStop),
              TextButton(
                key: const ValueKey('laptop-stt-cancel'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(44, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onCancel,
                child: RdText(
                  c.phase == LaptopDictationPhase.error ? 'Dismiss' : 'Cancel',
                  size: 12.5,
                  color: context.rd.muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
    final switched = AnimatedSwitcher(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: content,
    );
    if (reduced) return switched;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: switched,
    );
  }
}
