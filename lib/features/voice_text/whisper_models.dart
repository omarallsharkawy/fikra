import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Immutable `ggerganov/whisper.cpp` commit revision on HuggingFace.
const whisperModelRevision = '5359861c739e955e79d9a303bcbc70fb988958b1';

class SpikeModel {
  const SpikeModel(
    this.family,
    this.quantized, {
    this.localOnly = false,
    this.expectedBytesOverride,
    this.sha256Override,
  });

  final String family;
  final bool quantized;
  final bool localOnly;
  final int? expectedBytesOverride;
  final String? sha256Override;

  String get modelName => localOnly ? 'small-egy-cs-q5_1' : '$family${quantized ? '-q5_1' : ''}';

  /// Owner-supplied download labels; do not round these in the picker.
  String get downloadMb => localOnly
      ? throw StateError('Local-only models use their disk size')
      : switch ((family, quantized)) {
          ('tiny', true) => '30.7',
          ('base', true) => '56.9',
          ('small', true) => '181.3',
          ('tiny', false) => '74.1',
          ('base', false) => '141.1',
          _ => '465.0',
        };

  /// Exact expected byte size for pinned downloadable models at [whisperModelRevision].
  int? get expectedBytes => localOnly
      ? null
      : expectedBytesOverride ??
            switch ((family, quantized)) {
              ('tiny', true) => 32152673,
              ('base', true) => 59707625,
              ('small', true) => 190085487,
              ('tiny', false) => 77691713,
              ('base', false) => 147951465,
              ('small', false) => 487601967,
              _ => null,
            };

  /// Pinned lowercase hex SHA-256 digest for downloadable models at [whisperModelRevision].
  String? get sha256 => localOnly
      ? null
      : sha256Override ??
            switch ((family, quantized)) {
              ('tiny', true) => '818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7',
              ('base', true) => '422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898',
              ('small', true) => 'ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb',
              ('tiny', false) => 'be07e048e1e599ad46341c8d2a135645097a538221678b7acdd1b1919c6e1b21',
              ('base', false) => '60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe',
              ('small', false) => '1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b',
              _ => null,
            };

  // The labels use the same binary MB convention as Fmt.bytes. Reserve extra
  // headroom, including while replacing an existing file atomically.
  int get requiredFreeBytes => (double.parse(downloadMb) * 1024 * 1024 * 1.1).ceil() + 16 * 1024 * 1024;
  String get filename => 'ggml-$modelName.bin';
}

const spikeModels = [
  SpikeModel('tiny', true),
  SpikeModel('base', true),
  SpikeModel('small', true),
  SpikeModel('tiny', false),
  SpikeModel('base', false),
  SpikeModel('small', false),
];

const egyptianModel = SpikeModel('small', true, localOnly: true);
const allSpikeModels = [...spikeModels, egyptianModel];

String modelUrl(SpikeModel model) {
  if (model.localOnly) throw ArgumentError('Local-only model has no download URL');
  return 'https://huggingface.co/ggerganov/whisper.cpp/resolve/$whisperModelRevision/${model.filename}';
}

class _DigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}

/// A separate downloader supplies cancellation, idle timeout, HTTPS-only
/// redirects, strict byte caps, and SHA-256 verification missing from the
/// package downloader. Inference uses whisper_ggml with modelPath.
class SpikeModelStore {
  SpikeModelStore(
    this.directory, {
    HttpClient Function()? httpClientFactory,
    Uri Function(SpikeModel)? urlResolver,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new,
       _urlResolver = urlResolver ?? ((model) => Uri.parse(modelUrl(model)));

  static const _maxRedirects = 5;

  final Directory directory;
  final HttpClient Function() _httpClientFactory;
  final Uri Function(SpikeModel) _urlResolver;
  HttpClient? _client;
  bool _cancelled = false;

  File file(SpikeModel model) => File('${directory.path}/${model.filename}');

  /// Optional adb-supplied model: apply exactly the normal small Q5_1 checks.
  Future<int?> validatedEgyptianBytes() async {
    final local = file(egyptianModel);
    if (!await local.exists()) return null;
    await validate(egyptianModel);
    return local.length();
  }

  File _receipt(SpikeModel model) => File('${file(model).path}.json');

  void cancelDownload() {
    _cancelled = true;
    _client?.close(force: true);
  }

  Future<void> delete(SpikeModel model) async {
    for (final f in [file(model), _receipt(model), File('${file(model).path}.part')]) {
      if (await f.exists()) await f.delete();
    }
  }

  /// Verifies GGML structural header for all models, plus exact byte size and
  /// pinned SHA-256 integrity for downloadable models before native load.
  Future<void> validate(SpikeModel model, {File? candidate}) => _validate(model, candidate: candidate);

  Future<void> _validate(SpikeModel model, {File? candidate, String? precomputedSha256}) async {
    final f = candidate ?? file(model);
    if (!await f.exists()) throw StateError('Model missing. Download ${model.modelName} first.');
    final size = await f.length();
    final expectedBytes = model.expectedBytes;
    final expectedSha256 = model.sha256;
    if (model.localOnly) {
      if (size < 1024 * 1024) {
        throw const FormatException('Corrupt model: file too small. Delete and download again.');
      }
    } else {
      if (expectedBytes == null || expectedSha256 == null) {
        throw StateError('Missing pinned integrity metadata for ${model.modelName}.');
      }
      if (size != expectedBytes) {
        throw FormatException('Corrupt model: expected $expectedBytes bytes, got $size. Delete and download again.');
      }
    }
    final handle = await f.open();
    late final Uint8List header;
    try {
      header = await handle.read(48);
    } finally {
      await handle.close();
    }
    final data = ByteData.sublistView(header);
    // GGML_FILE_MAGIC 0x67676d6c is stored little endian (not ASCII "ggml").
    final layers = switch (model.family) {
      'tiny' => 4,
      'base' => 6,
      _ => 12,
    };
    final width = switch (model.family) {
      'tiny' => 384,
      'base' => 512,
      _ => 768,
    };
    if (header.length != 48 ||
        data.getUint32(0, Endian.little) != 0x67676d6c ||
        data.getInt32(4, Endian.little) != 51865 ||
        data.getInt32(8, Endian.little) != 1500 ||
        data.getInt32(12, Endian.little) != width ||
        data.getInt32(20, Endian.little) != layers ||
        data.getInt32(24, Endian.little) != 448 ||
        data.getInt32(28, Endian.little) != width ||
        data.getInt32(36, Endian.little) != layers ||
        data.getInt32(40, Endian.little) != 80 ||
        data.getInt32(44, Endian.little) % 1000 != (model.quantized ? 9 : 1)) {
      throw FormatException('Corrupt or wrong ${model.modelName} multilingual GGML model. Delete and download again.');
    }
    String? actualSha256;
    if (!model.localOnly) {
      actualSha256 = precomputedSha256 ?? (await sha256.bind(f.openRead()).first).toString();
      if (actualSha256 != expectedSha256) {
        throw const FormatException('Corrupt model: SHA-256 digest mismatch. Delete and download again.');
      }
    }
    if (candidate == null && await _receipt(model).exists()) {
      final receipt = jsonDecode(await _receipt(model).readAsString()) as Map<String, dynamic>;
      if (receipt['bytes'] != size) throw const FormatException('Corrupt model: size changed since download.');
      final receiptSha256 = receipt['sha256'];
      if (actualSha256 != null && receiptSha256 != null && receiptSha256 != actualSha256) {
        throw const FormatException('Corrupt model: SHA-256 changed since download.');
      }
    }
  }

  /// A killed process cannot run finally; report and clear its partial files.
  Future<List<String>> clearInterruptedDownloads() async {
    final interrupted = <String>[];
    for (final model in spikeModels) {
      final partial = File('${file(model).path}.part');
      if (await partial.exists()) {
        interrupted.add(model.modelName);
        await partial.delete();
      }
    }
    return interrupted;
  }

  Future<HttpClientResponse> _openHttpsResponse(HttpClient client, Uri initialUri) async {
    var currentUri = initialUri;
    for (var redirectCount = 0; ; redirectCount++) {
      if (_cancelled) throw StateError('Download cancelled. Retry to restart.');
      if (currentUri.scheme != 'https') {
        throw HttpException('Refusing non-HTTPS model download URL', uri: currentUri);
      }
      final request = await client.getUrl(currentUri).timeout(const Duration(seconds: 30));
      request.followRedirects = false;
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (!response.isRedirect) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(const Duration(seconds: 30));
      if (location == null || location.isEmpty) {
        throw HttpException('Model download redirect missing Location header', uri: currentUri);
      }
      if (redirectCount >= _maxRedirects) {
        throw HttpException('Model download exceeded $_maxRedirects redirects', uri: currentUri);
      }
      final nextUri = currentUri.resolve(location);
      if (nextUri.scheme != 'https') {
        throw HttpException('Refusing non-HTTPS redirect during model download', uri: nextUri);
      }
      currentUri = nextUri;
    }
  }

  Future<void> download(SpikeModel model, void Function(int, int) progress) async {
    if (model.localOnly) throw ArgumentError('Local-only model cannot be downloaded');
    final expectedBytes = model.expectedBytes;
    final expectedSha256 = model.sha256;
    if (expectedBytes == null || expectedSha256 == null) {
      throw StateError('Missing pinned integrity metadata for ${model.modelName}.');
    }
    _cancelled = false;
    final client = _httpClientFactory()..connectionTimeout = const Duration(seconds: 30);
    _client = client;
    final part = File('${file(model).path}.part');
    RandomAccessFile? output;
    try {
      await directory.create(recursive: true);
      final initialUri = _urlResolver(model);
      final response = await _openHttpsResponse(client, initialUri);
      if (response.statusCode != 200) throw HttpException('Model download HTTP ${response.statusCode}');
      if (response.contentLength > expectedBytes) {
        throw FormatException(
          'Corrupt model download: Content-Length (${response.contentLength}) exceeds expected size ($expectedBytes).',
        );
      }
      output = await part.open(mode: FileMode.write);
      final digestSink = _DigestSink();
      final hashInput = sha256.startChunkedConversion(digestSink);
      var received = 0;
      progress(0, response.contentLength);
      await for (final chunk in response.timeout(const Duration(seconds: 45))) {
        if (_cancelled) throw StateError('Download cancelled. Retry to restart.');
        if (received + chunk.length > expectedBytes) {
          throw FormatException(
            'Corrupt model download: received bytes exceed expected limit ($expectedBytes).',
          );
        }
        await output.writeFrom(chunk);
        hashInput.add(chunk);
        received += chunk.length;
        progress(received, response.contentLength);
      }
      await output.close();
      output = null;
      hashInput.close();
      if (_cancelled) throw StateError('Download cancelled.');
      if (response.contentLength > 0 && received != response.contentLength) {
        throw const FormatException('Download interrupted: byte count does not match Content-Length. Retry.');
      }
      final computedSha256 = digestSink.digest?.toString();
      if (received != expectedBytes) {
        throw FormatException('Corrupt model download: expected $expectedBytes bytes, got $received.');
      }
      if (computedSha256 != expectedSha256) {
        throw const FormatException('Corrupt model download: SHA-256 digest mismatch. Delete and download again.');
      }
      await _validate(model, candidate: part, precomputedSha256: computedSha256);
      await part.rename(file(model).path);
      await _receipt(model).writeAsString(
        jsonEncode({'bytes': received, 'sha256': computedSha256, 'url': initialUri.toString()}),
        flush: true,
      );
    } catch (error) {
      if (_cancelled) throw StateError('Download cancelled. Retry to restart.');
      rethrow;
    } finally {
      client.close(force: true);
      _client = null;
      try {
        await output?.close();
      } finally {
        if (await part.exists()) await part.delete();
      }
    }
  }
}
