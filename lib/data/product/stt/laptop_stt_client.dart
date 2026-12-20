import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../api/api_client.dart';
import '../models.dart';

/// Health report returned by the laptop local STT companion server (`GET /health`).
class LaptopSttStatus {
  const LaptopSttStatus({
    required this.ok,
    required this.liveDevice,
    required this.refineDevice,
    required this.liveModelReady,
    required this.refineModelReady,
    required this.vadReady,
    this.vramFreeMb,
    this.lanEnabled = false,
    this.authRequired = false,
    this.tokenValid,
    this.warnings = const [],
  });

  factory LaptopSttStatus.fromJson(Map<String, dynamic> json) => LaptopSttStatus(
    ok: json['ok'] as bool? ?? false,
    liveDevice: json['live_device'] as String? ?? 'cpu',
    refineDevice: json['refine_device'] as String? ?? 'cpu',
    liveModelReady: json['live_model_ready'] as bool? ?? false,
    refineModelReady: json['refine_model_ready'] as bool? ?? false,
    vadReady: json['vad_model_ready'] as bool? ?? false,
    vramFreeMb: (json['vram_free_mb'] as num?)?.toInt(),
    lanEnabled: json['lan_enabled'] as bool? ?? false,
    authRequired: json['auth_required'] as bool? ?? false,
    tokenValid: json['token_valid'] as bool?,
    warnings: [for (final item in (json['warnings'] as List? ?? const [])) if (item is String) item],
  );

  final bool ok;
  final String liveDevice;
  final String refineDevice;
  final bool liveModelReady;
  final bool refineModelReady;
  final bool vadReady;
  final int? vramFreeMb;
  final bool lanEnabled;
  final bool authRequired;
  final bool? tokenValid;
  final List<String> warnings;
}

sealed class LiveSttEvent {
  const LiveSttEvent();
}

final class LiveSttReady extends LiveSttEvent {
  const LiveSttReady({required this.liveDevice, required this.refineDevice});
  final String liveDevice;
  final String refineDevice;
}

final class LiveSttDelta extends LiveSttEvent {
  const LiveSttDelta({required this.segmentId, required this.committed, required this.tentative});
  final int segmentId;
  final String committed;
  final String tentative;
}

final class LiveSttRefined extends LiveSttEvent {
  const LiveSttRefined({required this.segmentId, required this.text});
  final int segmentId;
  final String text;
}

final class LiveSttChunkProgress extends LiveSttEvent {
  const LiveSttChunkProgress({required this.done, required this.total, required this.text});
  final int done;
  final int total;
  final String text;
}

final class LiveSttFinal extends LiveSttEvent {
  const LiveSttFinal({required this.text, this.durationSec, this.elapsedMs});
  final String text;
  final double? durationSec;
  final int? elapsedMs;
}

final class LiveSttError extends LiveSttEvent {
  const LiveSttError(this.code, this.message);
  final String code;
  final String message;
}

abstract interface class LaptopSttTransport {
  Future<void> addAudio(List<int> pcm16Bytes);
  Future<void> stopAndRefine();
  Future<void> cancel();
  Stream<LiveSttEvent> get events;
  Future<void> close();
}

/// Client for the laptop-hosted local STT companion server (`127.0.0.1:8765` over `adb reverse`).
class LaptopSttClient {
  LaptopSttClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(minutes: 15),
              sendTimeout: const Duration(minutes: 10),
            ),
          );

  final Dio _dio;

  static bool _isPrivateLanHost(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final nums = parts.map(int.tryParse).toList();
    if (nums.any((n) => n == null || n < 0 || n > 255)) return false;
    final a = nums[0]!, b = nums[1]!;
    return a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
  }

  static bool isPrivateLanUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final candidate = trimmed.contains('://') ? trimmed : 'http://$trimmed';
    final uri = Uri.tryParse(candidate);
    if (uri == null || uri.host.isEmpty) return false;
    return _isPrivateLanHost(uri.host);
  }

  /// Validates that cleartext HTTP is used strictly for loopback or RFC-1918 private LAN IPs.
  static Uri normalizeEndpoint(String raw, {bool allowPrivateLan = true}) {
    var trimmed = raw.trim();
    if (trimmed.isNotEmpty && !trimmed.contains('://')) {
      final probe = Uri.tryParse('http://$trimmed');
      if (probe != null &&
          (probe.host == '127.0.0.1' ||
              probe.host == 'localhost' ||
              probe.host == '::1' ||
              _isPrivateLanHost(probe.host))) {
        trimmed = 'http://$trimmed';
      }
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException('Enter a valid http://127.0.0.1:8765, private LAN IP, or https:// URL.');
    }
    final isLoopback = uri.host == '127.0.0.1' || uri.host == 'localhost' || uri.host == '::1';
    final isAllowedLan = allowPrivateLan && _isPrivateLanHost(uri.host);
    if (uri.scheme == 'http' && !isLoopback && !isAllowedLan) {
      throw const FormatException(
        'HTTP is only allowed for 127.0.0.1 / localhost or private Wi-Fi LAN IPs. Use HTTPS otherwise.',
      );
    }
    return uri;
  }

  String _unreachableMessage(String rawUrl, Uri base) => isPrivateLanUrl(rawUrl)
      ? 'Cannot reach laptop over Wi-Fi (${base.host}:${base.port}). Check same Wi-Fi/hotspot, server start.sh --lan, and laptop firewall (port 8765).'
      : 'Cannot reach laptop over USB (${base.host}:${base.port}). Run start.sh and adb reverse tcp:8765 tcp:8765.';

  Future<LaptopSttStatus> health(String rawUrl, {String token = ''}) async {
    final base = normalizeEndpoint(rawUrl);
    final trimmed = token.trim();
    final target = trimmed.isEmpty
        ? base.resolve('/health')
        : base.resolve('/health').replace(queryParameters: {'token': trimmed});
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        target.toString(),
        options: Options(
          receiveTimeout: const Duration(seconds: 6),
          headers: {if (trimmed.isNotEmpty) 'X-Fikrah-Token': trimmed},
        ),
      );
      final data = res.data;
      if (data == null) throw const ProductFailure(FailureKind.unavailable);
      return LaptopSttStatus.fromJson(data);
    } on DioException catch (error) {
      final code = error.response?.statusCode;
      if (code == 401 || code == 403) {
        throw const FormatException(
          'Pairing token missing or wrong. Open Me → Local STT (Laptop) and enter the Wi-Fi pairing token.',
        );
      }
      throw ApiClient.fromDioException(error);
    }
  }

  Future<LaptopSttTransport> openLive(String rawUrl, {String mode = 'hybrid', String token = ''}) async {
    final base = normalizeEndpoint(rawUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final trimmed = token.trim();
    final params = <String, String>{
      'mode': mode,
      if (trimmed.isNotEmpty) 'token': trimmed,
    };
    final wsUri = base.replace(
      scheme: wsScheme,
      path: '/ws/live',
      queryParameters: params,
    );
    try {
      final socket = await WebSocket.connect(
        wsUri.toString(),
        headers: {if (trimmed.isNotEmpty) 'X-Fikrah-Token': trimmed},
      ).timeout(const Duration(seconds: 6));
      socket.pingInterval = const Duration(seconds: 15);
      return _WebSocketSttTransport(socket);
    } on WebSocketException catch (e) {
      final msg = e.message.toLowerCase();
      if (msg.contains('403') || msg.contains('not upgraded to websocket')) {
        throw const FormatException(
          'Pairing token missing or wrong. Open Me → Local STT (Laptop) and enter the Wi-Fi pairing token.',
        );
      }
      rethrow;
    } on TimeoutException {
      throw FormatException(_unreachableMessage(rawUrl, base));
    } on SocketException {
      throw FormatException(_unreachableMessage(rawUrl, base));
    }
  }

  /// Uploads a short or long audio file for Silero-VAD chunked transcription with SSE progress.
  Future<String> transcribeFile(
    String rawUrl,
    RecordedClip clip, {
    String mode = 'hybrid',
    String token = '',
    CancelToken? cancelToken,
    void Function(int done, int total, String partial)? onProgress,
  }) async {
    final base = normalizeEndpoint(rawUrl);
    final file = File(clip.path);
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(file.path, filename: file.uri.pathSegments.last),
    });
    final headers = <String, String>{
      'Accept': 'text/event-stream',
      if (token.trim().isNotEmpty) 'X-Fikrah-Token': token.trim(),
    };
    try {
      final response = await _dio.post<ResponseBody>(
        base.resolve('/v1/transcriptions').replace(queryParameters: {'mode': mode}).toString(),
        data: form,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: headers,
        ),
      );
      final body = response.data;
      if (body == null) throw const ProductFailure(FailureKind.unavailable);
      var buffer = '';
      String? finalText;
      await for (final chunk in body.stream.cast<List<int>>().transform(utf8.decoder)) {
        buffer += chunk.replaceAll('\r\n', '\n');
        var split = buffer.indexOf('\n\n');
        while (split != -1) {
          final frame = buffer.substring(0, split);
          buffer = buffer.substring(split + 2);
          for (final line in frame.split('\n')) {
            if (!line.startsWith('data:')) continue;
            final payload = line.substring(5).trim();
            if (payload.isEmpty) continue;
            final decoded = jsonDecode(payload);
            if (decoded is! Map<String, dynamic>) continue;
            final event = parseLiveSttEvent(decoded);
            if (event is LiveSttChunkProgress) {
              onProgress?.call(event.done, event.total, event.text);
            } else if (event is LiveSttFinal) {
              finalText = event.text;
            } else if (event is LiveSttError) {
              throw FormatException(
                event.message.trim().isEmpty ? 'Local STT failed (${event.code}).' : event.message.trim(),
              );
            }
          }
          split = buffer.indexOf('\n\n');
        }
      }
      if (finalText == null) throw const ProductFailure(FailureKind.unavailable);
      return finalText;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      final code = error.response?.statusCode;
      if (code == 401 || code == 403) {
        throw const FormatException(
          'Pairing token missing or wrong. Open Me → Local STT (Laptop) and enter the Wi-Fi pairing token.',
        );
      }
      if (error.type == DioExceptionType.connectionError || error.type == DioExceptionType.connectionTimeout) {
        throw FormatException(_unreachableMessage(rawUrl, base));
      }
      throw ApiClient.fromDioException(error);
    }
  }
}

LiveSttEvent? parseLiveSttEvent(Map<String, dynamic> json) => switch (json['type']) {
  'ready' => LiveSttReady(
    liveDevice: json['live_device'] as String? ?? 'cpu',
    refineDevice: json['refine_device'] as String? ?? 'cpu',
  ),
  'delta' => LiveSttDelta(
    segmentId: (json['seg_id'] as num?)?.toInt() ?? 0,
    committed: json['committed'] as String? ?? '',
    tentative: json['tentative'] as String? ?? '',
  ),
  'refined' => LiveSttRefined(
    segmentId: (json['seg_id'] as num?)?.toInt() ?? 0,
    text: json['text'] as String? ?? '',
  ),
  'chunk_progress' => LiveSttChunkProgress(
    done: (json['done'] as num?)?.toInt() ?? 0,
    total: (json['total'] as num?)?.toInt() ?? 0,
    text: json['text'] as String? ?? '',
  ),
  'final' => LiveSttFinal(
    text: json['text'] as String? ?? '',
    durationSec: (json['duration_sec'] as num?)?.toDouble(),
    elapsedMs: (json['elapsed_ms'] as num?)?.toInt(),
  ),
  'error' => LiveSttError(
    json['code'] as String? ?? 'stt_error',
    json['message'] as String? ?? 'Local transcription error',
  ),
  _ => null,
};

class _WebSocketSttTransport implements LaptopSttTransport {
  _WebSocketSttTransport(this._socket) {
    _sub = _socket.listen(
      (raw) {
        if (raw is! String) return;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            final event = parseLiveSttEvent(decoded);
            if (event != null && !_events.isClosed) _events.add(event);
          }
        } catch (_) {
          /* Ignore malformed frames without crashing dictation. */
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!_events.isClosed) _events.add(LiveSttError('socket_error', error.toString()));
      },
      onDone: () {
        if (!_events.isClosed) unawaited(_events.close());
      },
    );
  }

  final WebSocket _socket;
  final _events = StreamController<LiveSttEvent>.broadcast();
  StreamSubscription<dynamic>? _sub;
  bool _closed = false;

  @override
  Stream<LiveSttEvent> get events => _events.stream;

  @override
  Future<void> addAudio(List<int> pcm16Bytes) async {
    if (_closed || _socket.readyState != WebSocket.open) return;
    _socket.add(pcm16Bytes);
  }

  @override
  Future<void> stopAndRefine() async {
    if (_closed || _socket.readyState != WebSocket.open) return;
    _socket.add(jsonEncode(const {'cmd': 'stop'}));
  }

  @override
  Future<void> cancel() async {
    if (_closed || _socket.readyState != WebSocket.open) return;
    _socket.add(jsonEncode(const {'cmd': 'cancel'}));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub?.cancel();
    try {
      await _socket.close();
    } catch (_) {
      /* Already closed. */
    }
    if (!_events.isClosed) await _events.close();
  }
}
