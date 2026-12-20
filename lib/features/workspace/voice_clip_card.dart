import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/format.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/voice_player.dart' show voicePlaybackCoordinator;
import '../../l10n/localizations.dart';

/// Warm Editorial audio clip card with lazy `just_audio` playback, optional
/// `Transcribe` action, transcribed badge, and remove control.
class ProductVoiceClipCard extends StatefulWidget {
  const ProductVoiceClipCard({
    super.key,
    required this.path,
    required this.name,
    this.durationMs = 0,
    this.transcribed = false,
    this.transcribing = false,
    this.progressLabel,
    this.onTranscribe,
    this.onDelete,
  });

  final String path;
  final String name;
  final int durationMs;
  final bool transcribed;
  final bool transcribing;
  final String? progressLabel;
  final VoidCallback? onTranscribe;
  final VoidCallback? onDelete;

  @override
  State<ProductVoiceClipCard> createState() => _ProductVoiceClipCardState();
}

class _ProductVoiceClipCardState extends State<ProductVoiceClipCard> {
  AudioPlayer? _player;
  StreamSubscription<PlayerState>? _sub;
  bool _playing = false;
  bool _starting = false;
  bool _error = false;
  int _resolvedDurationMs = 0;
  int _gen = 0;

  int get _totalMs => widget.durationMs > 0 ? widget.durationMs : _resolvedDurationMs;

  void _disposePlayer() {
    voicePlaybackCoordinator.release(this);
    _sub?.cancel();
    _sub = null;
    final p = _player;
    _player = null;
    if (p != null) unawaited(p.dispose().catchError((Object _) {}));
  }

  @override
  void didUpdateWidget(covariant ProductVoiceClipCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _gen++;
      _disposePlayer();
      _playing = false;
      _starting = false;
      _error = false;
      _resolvedDurationMs = 0;
    }
  }

  Future<void> _prepare(int gen) async {
    if (!mounted || _gen != gen || _player != null) return;
    final path = widget.path;
    final player = AudioPlayer();
    StreamSubscription<PlayerState>? sub;
    try {
      sub = player.playerStateStream.listen((s) {
        if (s.processingState == ProcessingState.completed) {
          unawaited(player.pause().catchError((Object _) {}));
          unawaited(player.seek(Duration.zero).catchError((Object _) {}));
        }
        if (mounted && _gen == gen && identical(_player, player)) {
          setState(() => _playing = s.playing && s.processingState != ProcessingState.completed);
        }
      });
      final loaded = await player.setFilePath(path);
      if (!mounted || _gen != gen || widget.path != path || _player != null) {
        await sub.cancel();
        unawaited(player.dispose().catchError((Object _) {}));
        return;
      }
      _player = player;
      _sub = sub;
      if (loaded != null && loaded.inMilliseconds > 0) {
        _resolvedDurationMs = loaded.inMilliseconds;
      }
      setState(() {});
    } catch (_) {
      await sub?.cancel();
      unawaited(player.dispose().catchError((Object _) {}));
      rethrow;
    }
  }

  Future<void> _toggle() async {
    if (_error || _starting) return;
    if (_playing) {
      await _player?.pause();
      return;
    }
    final gen = _gen;
    setState(() => _starting = true);
    try {
      await voicePlaybackCoordinator.start(
        this,
        () async => await _player?.pause(),
        () {
          if (!mounted || _gen != gen) return;
          final p = _player;
          if (p == null) return;
          unawaited(
            p.play().catchError((Object _) {
              if (mounted && _gen == gen && identical(_player, p)) setState(() => _error = true);
            }),
          );
        },
        prepare: () => _prepare(gen),
        isActive: () => mounted && _gen == gen,
      );
    } catch (_) {
      if (mounted && _gen == gen) setState(() => _error = true);
    } finally {
      if (mounted && _gen == gen) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    _gen++;
    _disposePlayer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rd, l = context.l10n;
    final accent = c.dark ? c.limeBright : c.lime;
    return RdCard(
      padding: 11,
      margin: 8,
      borderColor: widget.transcribed ? accent.withValues(alpha: 0.45) : c.line,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            spacing: 10,
            children: [
              Material(
                color: _error ? c.surface2 : c.lime,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _error || _starting ? null : _toggle,
                  child: SizedBox.square(
                    dimension: 40,
                    child: Center(
                      child: _starting
                          ? SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: c.onLime),
                            )
                          : Icon(
                              _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              size: 22,
                              color: _error ? c.muted : c.onLime,
                            ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Row(
                      spacing: 6,
                      children: [
                        Expanded(
                          child: RdText(widget.name, size: 13.5, weight: FontWeight.w600, lines: 1),
                        ),
                        if (widget.transcribed) RdChip(l.rdTranscribed, small: true, selected: true),
                      ],
                    ),
                    StreamBuilder<Duration>(
                      stream: _player?.positionStream,
                      builder: (context, snap) {
                        final pos = snap.data ?? Duration.zero;
                        final total = _totalMs;
                        return Row(
                          spacing: 8,
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(99),
                                child: LinearProgressIndicator(
                                  value: total > 0 ? (pos.inMilliseconds / total).clamp(0.0, 1.0) : 0,
                                  minHeight: 4,
                                  backgroundColor: c.surface2,
                                  color: accent,
                                ),
                              ),
                            ),
                            RdText(
                              _error
                                  ? l.fileUnavailable
                                  : total > 0
                                  ? Fmt.duration(total)
                                  : '--:--',
                              size: 11.5,
                              color: _error ? c.red : c.muted,
                              lines: 1,
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
              if (widget.onDelete != null)
                IconButton(
                  tooltip: l.deleteRecording,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                  onPressed: widget.transcribing ? null : widget.onDelete,
                  icon: Icon(Icons.delete_outline_rounded, size: 19, color: c.muted),
                ),
            ],
          ),
          if (widget.onTranscribe != null || widget.transcribing)
            Row(
              spacing: 8,
              children: [
                if (widget.transcribing) ...[
                  SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                  ),
                  Expanded(
                    child: RdText(
                      widget.progressLabel ?? l.rdProc,
                      size: 12,
                      color: c.muted,
                      lines: 1,
                    ),
                  ),
                ] else ...[
                  const Spacer(),
                  RdButton(
                    l.apiTranscribe,
                    primary: false,
                    full: false,
                    icon: 'spark',
                    onPressed: widget.onTranscribe,
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}
