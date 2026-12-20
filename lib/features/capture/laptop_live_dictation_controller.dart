import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../../data/product/models.dart';
import '../../data/product/stt/laptop_stt_client.dart';
import 'live_stt_adapter.dart';

enum LaptopDictationPhase { idle, connecting, listening, refining, uploading, error }

/// Manages opt-in laptop-hosted live Arabic+English dictation and long-file
/// Silero-VAD chunked transcription, keeping the default Azure path untouched.
class LaptopLiveDictationController extends ChangeNotifier {
  LaptopLiveDictationController({
    required this.client,
    required this.permission,
    this.createRecorder,
  });

  final LaptopSttClient client;
  final Future<PermissionStatus> Function() permission;
  final AudioRecorder Function()? createRecorder;

  LaptopLiveAudioBridge? _bridge;
  CancelToken? _uploadCancel;
  void Function(String text)? _onFinalCallback;
  bool _disposed = false;

  LaptopDictationPhase phase = LaptopDictationPhase.idle;
  String committedText = '';
  String tentativeText = '';
  String? errorMessage;
  String deviceBadge = '';
  bool minimized = false;
  int chunkDone = 0;
  int chunkTotal = 0;
  final Map<int, String> _segments = {};
  String _preservedPrefix = '';
  String _lastUrl = '';
  String _lastMode = 'hybrid';
  String _lastToken = '';
  int _reconnectAttempts = 0;

  bool get active =>
      phase == LaptopDictationPhase.connecting ||
      phase == LaptopDictationPhase.listening ||
      phase == LaptopDictationPhase.refining ||
      phase == LaptopDictationPhase.uploading;

  String get fullPreviewText => '$committedText $tentativeText'.trim();

  String _withPrefix(String text) {
    final trimmed = text.trim();
    if (_preservedPrefix.isEmpty) return trimmed;
    if (trimmed.isEmpty) return _preservedPrefix;
    return '$_preservedPrefix $trimmed';
  }

  String _describeDrop(String url) {
    final isLoopback = url.contains('127.0.0.1') || url.contains('localhost');
    return isLoopback
        ? 'USB tunnel dropped — reconnect cable or run adb reverse tcp:8765 tcp:8765, or switch to Wi-Fi LAN.'
        : 'Wi-Fi LAN connection dropped — verify same network, server --lan mode, and pairing token.';
  }

  void toggleMinimized() {
    minimized = !minimized;
    _emit();
  }

  /// Takes any unsaved preview text (e.g. after an error or disconnect) and resets the panel.
  String takeUnsavedText() {
    final saved = fullPreviewText;
    _segments.clear();
    committedText = '';
    tentativeText = '';
    errorMessage = null;
    minimized = false;
    phase = LaptopDictationPhase.idle;
    _emit();
    return saved;
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  /// Combines locked refined segments plus the current live utterance's committed prefix.
  String get combinedCommitted => committedText.trim();

  void _handleEvent(LiveSttEvent event) {
    if (_disposed) return;
    switch (event) {
      case LiveSttReady(:final liveDevice, :final refineDevice):
        deviceBadge = liveDevice == refineDevice ? liveDevice.toUpperCase() : '${liveDevice.toUpperCase()}/${refineDevice.toUpperCase()}';
        phase = LaptopDictationPhase.listening;
        _emit();
      case LiveSttDelta(:final segmentId, :final committed, :final tentative):
        final prev = [
          for (final entry in (_segments.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
            if (entry.key < segmentId) entry.value,
        ].join(' ');
        final cur = [if (prev.isNotEmpty) prev, if (committed.isNotEmpty) committed].join(' ');
        committedText = _withPrefix(cur);
        tentativeText = tentative;
        _emit();
      case LiveSttRefined(:final segmentId, :final text):
        if (text.trim().isNotEmpty) {
          _segments[segmentId] = text.trim();
        }
        final joined = [
          for (final entry in (_segments.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
            entry.value,
        ].join(' ');
        committedText = _withPrefix(joined);
        tentativeText = '';
        _emit();
      case LiveSttChunkProgress(:final done, :final total, :final text):
        chunkDone = done;
        chunkTotal = total;
        if (text.trim().isNotEmpty) {
          committedText = _withPrefix(text);
          tentativeText = '';
        }
        _emit();
      case LiveSttFinal(:final text):
        final merged = _withPrefix(text);
        committedText = merged;
        tentativeText = '';
        _preservedPrefix = '';
        _reconnectAttempts = 0;
        phase = LaptopDictationPhase.idle;
        errorMessage = null;
        chunkDone = 0;
        chunkTotal = 0;
        final cb = _onFinalCallback;
        _onFinalCallback = null;
        unawaited(_bridge?.cancel());
        _bridge = null;
        minimized = false;
        _emit();
        if (merged.isNotEmpty) cb?.call(merged);
      case LiveSttError(:final code, :final message):
        if ((code == 'socket_closed' || code == 'socket_error') &&
            (phase == LaptopDictationPhase.idle || phase == LaptopDictationPhase.error)) {
          return;
        }
        if (code == 'socket_closed' &&
            phase == LaptopDictationPhase.listening &&
            _reconnectAttempts < 1 &&
            _lastUrl.isNotEmpty &&
            _onFinalCallback != null) {
          _reconnectAttempts++;
          _preservedPrefix = fullPreviewText;
          _segments.clear();
          tentativeText = '';
          committedText = _preservedPrefix;
          final oldBridge = _bridge;
          _bridge = null;
          if (oldBridge != null) unawaited(oldBridge.dispose());
          unawaited(
            startLive(
              _lastUrl,
              mode: _lastMode,
              token: _lastToken,
              keepPrefix: true,
              onFinal: _onFinalCallback!,
            ),
          );
          return;
        }
        final kept = fullPreviewText;
        committedText = kept;
        tentativeText = '';
        errorMessage = code == 'socket_closed' || code == 'socket_error'
            ? _describeDrop(_lastUrl)
            : message;
        phase = LaptopDictationPhase.error;
        unawaited(_bridge?.cancel());
        _bridge = null;
        _emit();
    }
  }

  /// Directly apply an event (useful for unit tests without WebSocket I/O).
  @visibleForTesting
  void handleEventForTest(LiveSttEvent event, {void Function(String text)? onFinal}) {
    if (onFinal != null) _onFinalCallback = onFinal;
    _handleEvent(event);
  }

  Future<void> startLive(
    String serverUrl, {
    String mode = 'hybrid',
    String token = '',
    bool keepPrefix = false,
    required void Function(String text) onFinal,
  }) async {
    if (active && !keepPrefix) return;
    _lastUrl = serverUrl;
    _lastMode = mode;
    _lastToken = token;
    _segments.clear();
    if (!keepPrefix) {
      _preservedPrefix = '';
      _reconnectAttempts = 0;
      committedText = '';
    }
    tentativeText = '';
    errorMessage = null;
    minimized = false;
    chunkDone = 0;
    chunkTotal = 0;
    deviceBadge = '';
    _onFinalCallback = onFinal;
    phase = LaptopDictationPhase.connecting;
    _emit();

    final bridge = LaptopLiveAudioBridge(
      client: client,
      permission: permission,
      createRecorder: createRecorder,
    );
    _bridge = bridge;
    try {
      await bridge.start(serverUrl, mode: mode, token: token, onEvent: _handleEvent);
      if (_disposed) return;
      if (phase == LaptopDictationPhase.connecting) {
        phase = LaptopDictationPhase.listening;
        _emit();
      }
    } catch (error) {
      _bridge = null;
      await bridge.dispose();
      errorMessage = error is ProductFailure
          ? (error.field == 'microphone_settings'
                ? 'Microphone permission blocked. Enable it in Settings.'
                : 'Microphone permission is required.')
          : error is FormatException
          ? error.message
          : _describeDrop(serverUrl);
      phase = LaptopDictationPhase.error;
      _emit();
    }
  }

  Future<void> stopAndRefine() async {
    final bridge = _bridge;
    if (bridge == null || phase != LaptopDictationPhase.listening) return;
    phase = LaptopDictationPhase.refining;
    _emit();
    await bridge.stopMicAndRequestRefine();
  }

  Future<void> pickAudioAndTranscribe(
    String serverUrl, {
    String mode = 'hybrid',
    String token = '',
    required void Function(String text) onFinal,
  }) async {
    if (active) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['m4a', 'mp3', 'wav', 'aac', 'ogg', 'flac', 'webm'],
    );
    if (picked.isEmpty) return;
    final file = picked.first;
    if (file.path == null) return;
    final ext = file.name.split('.').last.toLowerCase();
    final mime = switch (ext) {
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'aac' => 'audio/aac',
      'ogg' => 'audio/ogg',
      'flac' => 'audio/flac',
      'webm' => 'audio/webm',
      _ => 'audio/m4a',
    };

    _segments.clear();
    _preservedPrefix = '';
    committedText = '';
    tentativeText = '';
    errorMessage = null;
    minimized = false;
    chunkDone = 0;
    chunkTotal = 0;
    phase = LaptopDictationPhase.uploading;
    _emit();

    final cancelToken = CancelToken();
    _uploadCancel = cancelToken;
    try {
      final result = await client.transcribeFile(
        serverUrl,
        RecordedClip(file.path!, mime, Duration.zero),
        mode: mode,
        token: token,
        cancelToken: cancelToken,
        onProgress: (done, total, partial) {
          if (_disposed) return;
          chunkDone = done;
          chunkTotal = total;
          if (partial.trim().isNotEmpty) committedText = partial.trim();
          _emit();
        },
      );
      if (_disposed) return;
      phase = LaptopDictationPhase.idle;
      committedText = result.trim();
      chunkDone = 0;
      chunkTotal = 0;
      _emit();
      if (result.trim().isNotEmpty) onFinal(result.trim());
    } catch (error) {
      if (_disposed) return;
      if (error is DioException && CancelToken.isCancel(error)) {
        phase = LaptopDictationPhase.idle;
      } else {
        errorMessage = error is FormatException
            ? error.message
            : 'Audio transcription failed. Check laptop STT server & pairing token.';
        phase = LaptopDictationPhase.error;
      }
      chunkDone = 0;
      chunkTotal = 0;
      _emit();
    } finally {
      _uploadCancel = null;
    }
  }

  Future<void> cancel() async {
    _onFinalCallback = null;
    _uploadCancel?.cancel();
    _uploadCancel = null;
    final bridge = _bridge;
    _bridge = null;
    if (bridge != null) await bridge.dispose();
    phase = LaptopDictationPhase.idle;
    _preservedPrefix = '';
    _reconnectAttempts = 0;
    committedText = '';
    tentativeText = '';
    errorMessage = null;
    minimized = false;
    chunkDone = 0;
    chunkTotal = 0;
    _emit();
  }

  @override
  void dispose() {
    _disposed = true;
    _uploadCancel?.cancel();
    final bridge = _bridge;
    _bridge = null;
    if (bridge != null) unawaited(bridge.dispose());
    super.dispose();
  }
}
