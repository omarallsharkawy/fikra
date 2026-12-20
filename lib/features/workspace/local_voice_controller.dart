import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/files/attachment_store.dart';
import '../../data/ids.dart';
import '../../data/product/local_ui_store.dart';

class LocalVoiceClip {
  const LocalVoiceClip({
    required this.id,
    required this.path,
    required this.name,
    required this.mimeType,
    required this.durationMs,
    required this.createdAt,
    this.transcribed = false,
    this.noteId,
    this.projectId,
  });

  final String id;
  final String path;
  final String name;
  final String mimeType;
  final int durationMs;
  final DateTime createdAt;
  final bool transcribed;
  final String? noteId;
  final String? projectId;

  LocalVoiceClip copyWith({
    bool? transcribed,
    String? noteId,
    int? durationMs,
    bool clearProjectId = false,
  }) => LocalVoiceClip(
    id: id,
    path: path,
    name: name,
    mimeType: mimeType,
    durationMs: durationMs ?? this.durationMs,
    createdAt: createdAt,
    transcribed: transcribed ?? this.transcribed,
    noteId: noteId ?? this.noteId,
    projectId: clearProjectId ? null : projectId,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'path': path,
    'name': name,
    'mime_type': mimeType,
    'duration_ms': durationMs,
    'created_at': createdAt.toUtc().toIso8601String(),
    'transcribed': transcribed,
    'note_id': noteId,
    'project_id': projectId,
  };

  static LocalVoiceClip? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final path = raw['path'];
    final name = raw['name'];
    if (id is! String || path is! String || name is! String) return null;
    final mime = raw['mime_type'] is String ? raw['mime_type'] as String : 'audio/m4a';
    final dur = (raw['duration_ms'] as num?)?.toInt() ?? 0;
    final created = raw['created_at'] is String
        ? (DateTime.tryParse(raw['created_at'] as String) ?? DateTime.now())
        : DateTime.now();
    return LocalVoiceClip(
      id: id,
      path: path,
      name: name,
      mimeType: mime,
      durationMs: dur < 0 ? 0 : dur,
      createdAt: created,
      transcribed: raw['transcribed'] == true,
      noteId: raw['note_id'] is String ? raw['note_id'] as String : null,
      projectId: raw['project_id'] is String ? raw['project_id'] as String : null,
    );
  }
}

/// Device-owned audio clips attached to draft notes or saved notes so users can
/// record/import first, play back, and transcribe anytime later.
class LocalVoiceController extends ChangeNotifier {
  LocalVoiceController(this.store, {this.attachments});
  final LocalUiStore store;
  final AttachmentStore? attachments;

  String? accountId;
  List<LocalVoiceClip> _clips = const [];
  int _epoch = 0;
  bool _disposed = false;

  List<LocalVoiceClip> get allClips => _clips;
  int get totalCount => _clips.length;

  List<LocalVoiceClip> forDraft(String? projectId) {
    if (projectId == null) return const [];
    return _clips.where((c) => c.noteId == null && c.projectId == projectId).toList(growable: false);
  }

  List<LocalVoiceClip> forNote(String noteId) =>
      _clips.where((c) => c.noteId == noteId).toList(growable: false);

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  bool _valid(int ticket) => !_disposed && ticket == _epoch;

  static String _extFor(String name, String mimeType) {
    final dot = name.lastIndexOf('.');
    if (dot != -1 && dot + 1 < name.length) {
      final raw = name.substring(dot + 1).toLowerCase();
      if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(raw)) return raw;
    }
    return switch (mimeType.toLowerCase()) {
      'audio/mpeg' => 'mp3',
      'audio/wav' => 'wav',
      'audio/aac' => 'aac',
      'audio/ogg' => 'ogg',
      'audio/flac' => 'flac',
      'audio/webm' => 'webm',
      _ => 'm4a',
    };
  }

  Future<String> _persistPath(String sourcePath, String name, String mimeType) async {
    final storeRef = attachments;
    if (storeRef == null) return sourcePath;
    if (sourcePath.contains('${Platform.pathSeparator}attachments${Platform.pathSeparator}')) {
      return sourcePath;
    }
    try {
      if (File(sourcePath).existsSync()) {
        return await storeRef.persist(sourcePath, extension: _extFor(name, mimeType));
      }
    } catch (_) {
      // Keep original path when storage copy is unavailable (e.g. virtual test path).
    }
    return sourcePath;
  }

  Future<void> _save(String id, int ticket, List<LocalVoiceClip> next) async {
    final prev = _clips;
    _clips = List.unmodifiable(next);
    _emit();
    try {
      await store.update('account:$id', (record) {
        record['voice_clips'] = [for (final c in _clips) c.toJson()];
      });
    } catch (_) {
      if (_valid(ticket)) {
        _clips = prev;
        _emit();
      }
      rethrow;
    }
  }

  Future<void> bind(String? id) async {
    final ticket = ++_epoch;
    accountId = id;
    _clips = const [];
    _emit();
    if (id == null) return;
    try {
      final record = await store.read('account:$id');
      if (!_valid(ticket)) return;
      final raw = record['voice_clips'];
      if (raw is List) {
        _clips = List.unmodifiable(raw.map(LocalVoiceClip.fromJson).whereType<LocalVoiceClip>());
        _emit();
      }
    } catch (_) {
      // Ignore unreadable local clip metadata without breaking sign-in.
    }
  }

  Future<LocalVoiceClip?> attachToDraft({
    required String projectId,
    required String sourcePath,
    required String name,
    required String mimeType,
    int durationMs = 0,
  }) async {
    final id = accountId, ticket = _epoch;
    if (id == null) return null;
    final persisted = await _persistPath(sourcePath, name, mimeType);
    if (!_valid(ticket)) return null;
    final clip = LocalVoiceClip(
      id: newId(),
      path: persisted,
      name: name.trim().isEmpty ? 'Voice recording' : name.trim(),
      mimeType: mimeType,
      durationMs: durationMs < 0 ? 0 : durationMs,
      createdAt: DateTime.now(),
      projectId: projectId,
    );
    await _save(id, ticket, [..._clips, clip]);
    return clip;
  }

  Future<LocalVoiceClip?> attachToNote({
    required String noteId,
    required String sourcePath,
    required String name,
    required String mimeType,
    int durationMs = 0,
  }) async {
    final id = accountId, ticket = _epoch;
    if (id == null) return null;
    final persisted = await _persistPath(sourcePath, name, mimeType);
    if (!_valid(ticket)) return null;
    final clip = LocalVoiceClip(
      id: newId(),
      path: persisted,
      name: name.trim().isEmpty ? 'Voice recording' : name.trim(),
      mimeType: mimeType,
      durationMs: durationMs < 0 ? 0 : durationMs,
      createdAt: DateTime.now(),
      noteId: noteId,
    );
    await _save(id, ticket, [..._clips, clip]);
    return clip;
  }

  Future<void> bindDraftToNote(String projectId, String noteId) async {
    final id = accountId, ticket = _epoch;
    if (id == null) return;
    if (!_clips.any((c) => c.noteId == null && c.projectId == projectId)) return;
    final next = [
      for (final c in _clips)
        c.noteId == null && c.projectId == projectId ? c.copyWith(noteId: noteId, clearProjectId: true) : c,
    ];
    await _save(id, ticket, next);
  }

  Future<void> markTranscribed(String clipId) async {
    final id = accountId, ticket = _epoch;
    if (id == null) return;
    if (!_clips.any((c) => c.id == clipId && !c.transcribed)) return;
    final next = [for (final c in _clips) c.id == clipId ? c.copyWith(transcribed: true) : c];
    await _save(id, ticket, next);
  }

  Future<void> remove(String clipId) async {
    final id = accountId, ticket = _epoch;
    if (id == null) return;
    final target = _clips.where((c) => c.id == clipId).firstOrNull;
    if (target == null) return;
    final next = _clips.where((c) => c.id != clipId).toList(growable: false);
    await _save(id, ticket, next);
    if (target.path.contains('${Platform.pathSeparator}attachments${Platform.pathSeparator}')) {
      await AttachmentStore.deleteQuietly([target.path]);
    }
  }

  Future<void> pruneNote(String noteId) async {
    final id = accountId, ticket = _epoch;
    if (id == null) return;
    final doomed = _clips.where((c) => c.noteId == noteId).toList(growable: false);
    if (doomed.isEmpty) return;
    final next = _clips.where((c) => c.noteId != noteId).toList(growable: false);
    await _save(id, ticket, next);
    final persisted = [
      for (final c in doomed)
        if (c.path.contains('${Platform.pathSeparator}attachments${Platform.pathSeparator}')) c.path,
    ];
    if (persisted.isNotEmpty) await AttachmentStore.deleteQuietly(persisted);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
