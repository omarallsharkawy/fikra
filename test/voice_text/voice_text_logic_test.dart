import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fikra/features/voice_text/voice_text_backend.dart';
import 'package:fikra/features/voice_text/voice_text_controller.dart';
import 'package:fikra/features/voice_text/whisper_recordings.dart';
import 'package:fikra/features/voice_text/whisper_run.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_voice_text_backend.dart';

Uint8List _buildTinyQ51Payload(int totalBytes, {int fillByte = 0x5a}) {
  final bytes = Uint8List(totalBytes)..fillRange(48, totalBytes, fillByte);
  final header = ByteData.sublistView(bytes, 0, 48);
  final values = [0x67676d6c, 51865, 1500, 384, 6, 4, 448, 384, 6, 4, 80, 2009];
  for (var i = 0; i < values.length; i++) {
    header.setInt32(i * 4, values[i], Endian.little);
  }
  return bytes;
}

class _FakeHttpHeaders implements HttpHeaders {
  _FakeHttpHeaders(Map<String, String> values) : _values = {for (final e in values.entries) e.key.toLowerCase(): e.value};
  final Map<String, String> _values;

  @override
  String? value(String name) => _values[name.toLowerCase()];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeHttpClientResponse({
    required this.statusCode,
    required List<List<int>> chunks,
    int? contentLength,
    Map<String, String> headers = const {},
  }) : _chunks = chunks,
       contentLength = contentLength ?? chunks.fold<int>(0, (sum, c) => sum + c.length),
       headers = _FakeHttpHeaders(headers);

  final List<List<int>> _chunks;

  @override
  final int statusCode;

  @override
  final int contentLength;

  @override
  final HttpHeaders headers;

  @override
  bool get isRedirect => const {301, 302, 303, 307, 308}.contains(statusCode);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.fromIterable(_chunks).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._responder, this.uri);
  final Future<HttpClientResponse> Function(Uri uri, bool followRedirects) _responder;
  @override
  final Uri uri;
  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() => _responder(uri, followRedirects);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._responder);
  final Future<HttpClientResponse> Function(Uri uri, bool followRedirects) _responder;
  @override
  Duration? connectionTimeout;
  final List<Uri> requestedUris = [];

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requestedUris.add(url);
    return _FakeHttpClientRequest(_responder, url);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('every finished run prints one JSON line and appends the same line', () async {
    final dir = await Directory.systemTemp.createTemp('fikra-whisper-run');
    addTearDown(() => dir.delete(recursive: true));
    final store = RecordingStore(dir);
    final run = WhisperRun(spikeModels.first, 'ar', 4, 'wav_pcm16_16khz_mono', 12, 'file', {});
    run.values['text'] = 'فكرة\nكلام';
    final printed = <String>[];
    final result = await runZoned(
      () => run.finish(store),
      zoneSpecification: ZoneSpecification(print: (_, _, _, line) => printed.add(line)),
    );
    expect(printed, hasLength(1));
    expect(printed.single.startsWith('FIKRA_WHISPER '), isTrue);
    expect(printed.single.split('\n'), hasLength(1));
    final logged = jsonDecode(printed.single.substring(14)) as Map<String, dynamic>;
    expect(logged['text'], isNull);
    expect(logged['text_chars'], (result['text'] as String).length);
    expect(await File('${dir.path}/runs.jsonl').readAsLines(), printed);
  });

  test('a private note run prints its numbers without the text and keeps no history', () async {
    final dir = await Directory.systemTemp.createTemp('fikra-whisper-run');
    addTearDown(() => dir.delete(recursive: true));
    final run = WhisperRun(spikeModels.first, 'ar', 4, 'wav_pcm16_16khz_mono', 12, 'file', {});
    run.values['text'] = 'كلام خاص';
    final printed = <String>[];
    final result = await runZoned(
      () => run.finish(RecordingStore(dir), private: true),
      zoneSpecification: ZoneSpecification(print: (_, _, _, line) => printed.add(line)),
    );
    expect(result['text'], 'كلام خاص');
    expect(printed, hasLength(1));
    expect(printed.single, isNot(contains('كلام')));
    final logged = jsonDecode(printed.single.substring(14)) as Map<String, Object?>;
    expect(logged['text'], isNull);
    expect(logged['text_chars'], 8);
    expect(logged['wall_ms'], result['wall_ms']);
    expect(await File('${dir.path}/runs.jsonl').exists(), isFalse);
  });

  test('local Egyptian model requires the existing small Q5_1 header validation', () async {
    final dir = await Directory.systemTemp.createTemp('fikra-egyptian-model');
    addTearDown(() => dir.delete(recursive: true));
    final store = SpikeModelStore(dir);
    expect(await store.validatedEgyptianBytes(), isNull);
    final header = ByteData(48);
    final values = [0x67676d6c, 51865, 1500, 768, 12, 12, 448, 768, 12, 12, 80, 2009];
    for (var i = 0; i < values.length; i++) {
      header.setInt32(i * 4, values[i], Endian.little);
    }
    final file = store.file(egyptianModel);
    final handle = await file.open(mode: FileMode.write);
    try {
      await handle.writeFrom(header.buffer.asUint8List());
      await handle.truncate(2 * 1024 * 1024);
    } finally {
      await handle.close();
    }
    expect(await store.validatedEgyptianBytes(), 2 * 1024 * 1024);
    final changed = await file.open(mode: FileMode.write);
    try {
      header.setInt32(44, 1, Endian.little); // F16 is not the advertised Q5_1.
      await changed.writeFrom(header.buffer.asUint8List());
      await changed.truncate(2 * 1024 * 1024);
    } finally {
      await changed.close();
    }
    await expectLater(store.validatedEgyptianBytes(), throwsFormatException);
    expect(file.path.endsWith('/ggml-small-egy-cs-q5_1.bin'), isTrue);
    expect(() => modelUrl(egyptianModel), throwsArgumentError);
    final run = WhisperRun(egyptianModel, 'ar', 4, 'wav_pcm16_16khz_mono', 12, 'file', {});
    expect(run.values['model'], 'ggml-small-egy-cs-q5_1.bin');
    expect(run.values['model_url'], isNull);
  });

  test('owner-supplied sizes are exact, ordered smallest first, with free-space headroom', () {
    expect(spikeModels.map((m) => m.downloadMb), ['30.7', '56.9', '181.3', '74.1', '141.1', '465.0']);
    for (final model in spikeModels) {
      expect(model.requiredFreeBytes, greaterThan(double.parse(model.downloadMb) * 1024 * 1024));
    }
  });

  test('recording store retains ten, removes evicted files and persists deletion', () async {
    final dir = await Directory.systemTemp.createTemp('fikra-voice-text-test');
    addTearDown(() => dir.delete(recursive: true));
    final store = RecordingStore(dir);
    var clips = <SpikeRecording>[];
    for (var i = 0; i < 11; i++) {
      final path = '${dir.path}/$i.wav';
      await File(path).writeAsBytes([0]);
      clips = await store.add(SpikeRecording(path, 'wav_pcm16_16khz_mono', 1), clips);
    }
    expect(clips, hasLength(10));
    expect(await File('${dir.path}/0.wav').exists(), isFalse);
    final removed = clips.first;
    clips = await store.remove(removed, clips);
    expect(await File(removed.path).exists(), isFalse);
    expect(await store.load(), hasLength(9));
    await store.appendRun('FIKRA_WHISPER {"text":"فكرة"}');
    expect(await File('${dir.path}/runs.jsonl').readAsLines(), ['FIKRA_WHISPER {"text":"فكرة"}']);
  });

  test('space failure prevents network and transcription history stays bounded', () async {
    final fake = FakeVoiceTextBackend()..spaceIssue = VoiceTextIssue.storage;
    final c = VoiceTextController(
      fake,
      settings: FakeVoiceTextSettings(),
      claimMicrophone: () => true,
      releaseMicrophone: () {},
    );
    addTearDown(c.dispose);
    await c.initialize();
    await c.download();
    expect(fake.downloads, 0);
    expect(c.issue, VoiceTextIssue.storage);
    fake.seed();
    await c.initialize();
    for (var i = 0; i < 7; i++) {
      await c.transcribe();
    }
    expect(c.history, hasLength(5));
  });

  test('permission denial and recorder failure release the microphone lease', () async {
    var claimed = false;
    final fake = FakeVoiceTextBackend()..recordIssue = VoiceTextIssue.permission;
    final c = VoiceTextController(
      fake,
      settings: FakeVoiceTextSettings(),
      claimMicrophone: () {
        claimed = true;
        return true;
      },
      releaseMicrophone: () {
        claimed = false;
      },
    );
    addTearDown(c.dispose);
    await c.initialize();
    await c.start();
    expect(c.issue, VoiceTextIssue.permission);
    expect(claimed, isFalse);
    fake.recordIssue = null;
    fake.stopIssue = VoiceTextIssue.empty;
    await c.start();
    expect(claimed, isTrue);
    await c.stop();
    expect(claimed, isFalse);
    expect(c.issue, VoiceTextIssue.empty);
  });

  test('validate rejects tampered 1 MiB tiny-q5_1 payload with valid GGML header', () async {
    final modelDir = await Directory.systemTemp.createTemp('fikra-tampered-1mib');
    addTearDown(() => modelDir.delete(recursive: true));
    const model = SpikeModel('tiny', true);
    final store = SpikeModelStore(modelDir);
    final candidate = File('${store.file(model).path}.part');
    await candidate.writeAsBytes(_buildTinyQ51Payload(1024 * 1024), flush: true);
    await expectLater(store.validate(model, candidate: candidate), throwsFormatException);
  });

  test('validate rejects exact-size payload whose SHA-256 does not match pinned digest', () async {
    final modelDir = await Directory.systemTemp.createTemp('fikra-tampered-hash');
    addTearDown(() => modelDir.delete(recursive: true));
    final expectedPayload = _buildTinyQ51Payload(4096, fillByte: 0x11);
    final tamperedPayload = _buildTinyQ51Payload(4096, fillByte: 0x22);
    final model = SpikeModel(
      'tiny',
      true,
      expectedBytesOverride: expectedPayload.length,
      sha256Override: sha256.convert(expectedPayload).toString(),
    );
    final store = SpikeModelStore(modelDir);
    final candidate = File('${store.file(model).path}.part');
    await candidate.writeAsBytes(tamperedPayload, flush: true);
    await expectLater(store.validate(model, candidate: candidate), throwsFormatException);
  });

  test('download follows HTTPS redirects, verifies SHA-256, and writes receipt digest', () async {
    final modelDir = await Directory.systemTemp.createTemp('fikra-valid-download');
    addTearDown(() => modelDir.delete(recursive: true));
    final payload = _buildTinyQ51Payload(4096, fillByte: 0x33);
    final expectedDigest = sha256.convert(payload).toString();
    final model = SpikeModel('tiny', true, expectedBytesOverride: payload.length, sha256Override: expectedDigest);
    final client = _FakeHttpClient((uri, followRedirects) async {
      expect(followRedirects, isFalse);
      if (uri.path == '/cdn-hop/ggml-tiny-q5_1.bin') {
        return _FakeHttpClientResponse(
          statusCode: 307,
          chunks: const [],
          headers: {'location': 'https://cdn-lfs.huggingface.co/signed/ggml-tiny-q5_1.bin'},
        );
      }
      if (uri.host == 'huggingface.co') {
        return _FakeHttpClientResponse(
          statusCode: 302,
          chunks: const [],
          headers: {'location': '/cdn-hop/ggml-tiny-q5_1.bin'},
        );
      }
      return _FakeHttpClientResponse(
        statusCode: 200,
        chunks: [payload.sublist(0, 1024), payload.sublist(1024)],
      );
    });
    final store = SpikeModelStore(modelDir, httpClientFactory: () => client);
    final progressEvents = <(int, int)>[];
    await store.download(model, (received, total) => progressEvents.add((received, total)));
    expect(client.requestedUris, [
      Uri.parse(modelUrl(model)),
      Uri.parse('https://huggingface.co/cdn-hop/ggml-tiny-q5_1.bin'),
      Uri.parse('https://cdn-lfs.huggingface.co/signed/ggml-tiny-q5_1.bin'),
    ]);
    expect(progressEvents.last, (payload.length, payload.length));
    expect(await store.file(model).exists(), isTrue);
    expect(await File('${store.file(model).path}.part').exists(), isFalse);
    final receipt = jsonDecode(await File('${store.file(model).path}.json').readAsString()) as Map<String, dynamic>;
    expect(receipt['bytes'], payload.length);
    expect(receipt['sha256'], expectedDigest);
    expect(receipt['url'], modelUrl(model));
    await store.validate(model);
  });

  test('download rejects oversized Content-Length and oversized streamed payloads and deletes part file', () async {
    final modelDir = await Directory.systemTemp.createTemp('fikra-oversized-download');
    addTearDown(() => modelDir.delete(recursive: true));
    final payload = _buildTinyQ51Payload(2048, fillByte: 0x44);
    final model = SpikeModel(
      'tiny',
      true,
      expectedBytesOverride: payload.length,
      sha256Override: sha256.convert(payload).toString(),
    );

    final oversizedHeaderStore = SpikeModelStore(
      modelDir,
      httpClientFactory: () => _FakeHttpClient((uri, followRedirects) async {
        expect(followRedirects, isFalse);
        return _FakeHttpClientResponse(
          statusCode: 200,
          chunks: [payload],
          contentLength: payload.length + 1,
        );
      }),
    );
    await expectLater(oversizedHeaderStore.download(model, (_, _) {}), throwsFormatException);
    expect(await File('${oversizedHeaderStore.file(model).path}.part').exists(), isFalse);
    expect(await oversizedHeaderStore.file(model).exists(), isFalse);

    final oversizedStreamStore = SpikeModelStore(
      modelDir,
      httpClientFactory: () => _FakeHttpClient((uri, followRedirects) async {
        expect(followRedirects, isFalse);
        return _FakeHttpClientResponse(
          statusCode: 200,
          chunks: [payload, Uint8List(64)],
          contentLength: -1,
        );
      }),
    );
    await expectLater(oversizedStreamStore.download(model, (_, _) {}), throwsFormatException);
    expect(await File('${oversizedStreamStore.file(model).path}.part').exists(), isFalse);
    expect(await oversizedStreamStore.file(model).exists(), isFalse);
  });

  test('download rejects HTTPS-to-HTTP redirect downgrade and excessive redirects', () async {
    final modelDir = await Directory.systemTemp.createTemp('fikra-redirect-download');
    addTearDown(() => modelDir.delete(recursive: true));
    final payload = _buildTinyQ51Payload(2048, fillByte: 0x55);
    final model = SpikeModel(
      'tiny',
      true,
      expectedBytesOverride: payload.length,
      sha256Override: sha256.convert(payload).toString(),
    );

    final downgradeClient = _FakeHttpClient((uri, followRedirects) async {
      expect(followRedirects, isFalse);
      return _FakeHttpClientResponse(
        statusCode: 302,
        chunks: const [],
        headers: {'location': 'http://insecure.example.com/ggml-tiny-q5_1.bin'},
      );
    });
    final downgradeStore = SpikeModelStore(modelDir, httpClientFactory: () => downgradeClient);
    await expectLater(downgradeStore.download(model, (_, _) {}), throwsA(isA<HttpException>()));
    expect(downgradeClient.requestedUris, hasLength(1));
    expect(await File('${downgradeStore.file(model).path}.part').exists(), isFalse);
    expect(await downgradeStore.file(model).exists(), isFalse);

    var hops = 0;
    final loopClient = _FakeHttpClient((uri, followRedirects) async {
      expect(followRedirects, isFalse);
      hops++;
      return _FakeHttpClientResponse(
        statusCode: 302,
        chunks: const [],
        headers: {'location': 'https://huggingface.co/loop/$hops'},
      );
    });
    final loopStore = SpikeModelStore(modelDir, httpClientFactory: () => loopClient);
    await expectLater(loopStore.download(model, (_, _) {}), throwsA(isA<HttpException>()));
    expect(hops, 6);
    expect(await File('${loopStore.file(model).path}.part').exists(), isFalse);
  });

  test('download rejects tampered payload before rename and deletes part file', () async {
    final modelDir = await Directory.systemTemp.createTemp('fikra-tampered-download');
    addTearDown(() => modelDir.delete(recursive: true));
    final expectedPayload = _buildTinyQ51Payload(2048, fillByte: 0x66);
    final tamperedPayload = _buildTinyQ51Payload(2048, fillByte: 0x77);
    final model = SpikeModel(
      'tiny',
      true,
      expectedBytesOverride: expectedPayload.length,
      sha256Override: sha256.convert(expectedPayload).toString(),
    );
    final store = SpikeModelStore(
      modelDir,
      httpClientFactory: () => _FakeHttpClient((uri, followRedirects) async {
        expect(followRedirects, isFalse);
        return _FakeHttpClientResponse(statusCode: 200, chunks: [tamperedPayload]);
      }),
    );
    await expectLater(store.download(model, (_, _) {}), throwsFormatException);
    expect(await File('${store.file(model).path}.part').exists(), isFalse);
    expect(await store.file(model).exists(), isFalse);
    expect(await File('${store.file(model).path}.json').exists(), isFalse);
  });
}
