import 'dart:async';

import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../../data/product/models.dart';
import '../../data/product/stt/laptop_stt_client.dart';

/// Streams 16 kHz mono PCM16 frames from the phone microphone to the laptop STT server.
class LaptopLiveAudioBridge {
  LaptopLiveAudioBridge({
    required this.client,
    required this.permission,
    AudioRecorder Function()? createRecorder,
  }) : _createRecorder = createRecorder ?? AudioRecorder.new;

  final LaptopSttClient client;
  final Future<PermissionStatus> Function() permission;
  final AudioRecorder Function() _createRecorder;

  AudioRecorder? _recorder;
  LaptopSttTransport? _transport;
  StreamSubscription<List<int>>? _micSub;
  StreamSubscription<LiveSttEvent>? _evtSub;

  Future<void> start(
    String serverUrl, {
    String mode = 'hybrid',
    String token = '',
    required void Function(LiveSttEvent event) onEvent,
  }) async {
    final status = await permission();
    if (status.isPermanentlyDenied || status.isRestricted) {
      throw const ProductFailure(FailureKind.validation, field: 'microphone_settings');
    }
    if (!status.isGranted) {
      throw const ProductFailure(FailureKind.validation, field: 'microphone');
    }
    final transport = await client.openLive(serverUrl, mode: mode, token: token);
    _transport = transport;
    _evtSub = transport.events.listen(
      onEvent,
      onDone: () => onEvent(const LiveSttError('socket_closed', 'Connection dropped.')),
    );

    final recorder = _recorder ??= _createRecorder();
    final stream = await recorder.startStream(
      const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1),
    );
    _micSub = stream.listen(
      (bytes) => unawaited(transport.addAudio(bytes)),
      onError: (Object error) => onEvent(LiveSttError('mic_error', error.toString())),
    );
  }

  Future<void> stopMicAndRequestRefine() async {
    try {
      await _micSub?.cancel();
      _micSub = null;
      await _recorder?.stop();
    } catch (_) {
      /* Proceed to finalize buffered audio on laptop. */
    }
    await _transport?.stopAndRefine();
  }

  Future<void> cancel() async {
    try {
      await _micSub?.cancel();
      _micSub = null;
      await _recorder?.cancel();
    } catch (_) {
      /* Best-effort mic cancellation. */
    }
    try {
      await _transport?.cancel();
    } catch (_) {
      /* Best-effort remote cancellation. */
    }
    await _closeTransport();
  }

  Future<void> _closeTransport() async {
    await _evtSub?.cancel();
    _evtSub = null;
    final t = _transport;
    _transport = null;
    if (t != null) await t.close();
  }

  Future<void> dispose() async {
    await cancel();
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) {
      try {
        await recorder.dispose();
      } catch (_) {
        /* Best-effort teardown. */
      }
    }
  }
}
