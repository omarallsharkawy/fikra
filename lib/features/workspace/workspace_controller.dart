import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/ids.dart';
import '../../data/product/local_ui_store.dart';
import '../../data/product/models.dart';
import '../../data/product/repositories.dart';

class NoteDraft {
  String title = '', content = '';
  bool titleVisible = false;
  Set<String> tagIds = {};
  Map<String, Object?> toJson() => {
    'title': title,
    'content': content,
    'title_visible': titleVisible,
    'tag_ids': tagIds.toList(),
  };
}

/// Coordinates capabilities; widgets never advance processing or write storage.
class WorkspaceController extends ChangeNotifier {
  WorkspaceController(
    this.repository,
    this.attempts, {
    this.pollInterval = const Duration(seconds: 2),
    this.maxPolls = 12,
    this.onUnauthorized,
    this.onNoteSavedWithTags,
    this.onNoteDeleted,
    LocalUiStore? localUi,
  }) : localUi = localUi ?? MemoryLocalUiStore();
  final LocalUiStore localUi;
  final KnowledgeRepository repository;
  final AttemptStore attempts;
  final Duration pollInterval;
  final int maxPolls;
  final VoidCallback? onUnauthorized;
  final void Function(String account, String noteId, List<String> tagIds)? onNoteSavedWithTags;
  final void Function(String noteId)? onNoteDeleted;
  String? accountId, selectedProjectId;
  List<KnowledgeProject> projects = const [];
  List<KnowledgeNote> notes = const [];
  KnowledgeNote? detail;
  List<NoteSourceReference> related = const [];
  KnowledgeGraph graph = const KnowledgeGraph();
  List<NoteSearchResult>? results;
  String query = '';
  bool loading = false, busy = false, searching = false, graphLoading = false, detailLoading = false;
  bool stillProcessing = false;
  ProductFailure? failure, attemptFailure, searchFailure, graphFailure, detailFailure;
  DateTime? retryAt;
  CreateAttempt? pendingAttempt;
  int knowledgeRevision = 0, _notesVersion = 0;
  String projectDraft = '';
  String? projectDraftId;
  Timer? _retryWake;
  final _drafts = <String, NoteDraft>{};
  Timer? _draftTimer;
  int _accountEpoch = 0, _draftRevision = 0, _draftWrite = 0;
  bool draftsReady = false, draftSaving = false, draftFailure = false, _draftDirty = false;

  Future<void> restoreDrafts() async {
    final account = accountId, ticket = _accountEpoch;
    if (_disposed || account == null || draftsReady) return;
    try {
      final value = await localUi.read('account:$account');
      if (_disposed || ticket != _accountEpoch) return;
      final records = value['drafts'];
      if (draftsReady) return;
      if (records is Map) {
        for (final entry in records.entries) {
          final raw = entry.value;
          if (entry.key is! String || raw is! Map || raw['title'] is! String || raw['content'] is! String) continue;
          _drafts[entry.key as String] = NoteDraft()
            ..title = raw['title'] as String
            ..content = raw['content'] as String
            ..titleVisible = raw['title_visible'] == true || (raw['title'] as String).isNotEmpty
            ..tagIds = raw['tag_ids'] is List ? (raw['tag_ids'] as List).whereType<String>().toSet() : <String>{};
        }
      }
      final attempt = pendingAttempt, general = projects.where((p) => p.isGeneral).firstOrNull;
      if (attempt != null && general != null) _hydrateAttemptDraft(attempt, general.id);
      draftsReady = true;
      draftFailure = false;
      _syncDraftSignals(external: true);
    } catch (_) {
      if (ticket == _accountEpoch && !_disposed) draftFailure = true;
    }
    if (ticket == _accountEpoch) _emit();
  }

  /// Device autosave never creates an API note. Snapshot before account changes.
  Future<void> flushDraft() => _flushDraft();

  Future<void> _flushDraft({bool notify = true}) async {
    _draftTimer?.cancel();
    final account = accountId, ticket = _accountEpoch, revision = _draftRevision;
    if (_disposed || account == null || !draftsReady || !_draftDirty) return;
    final snapshot = {for (final e in _drafts.entries) e.key: e.value.toJson()};
    final write = ++_draftWrite;
    draftSaving = true;
    if (notify) _emit();
    try {
      await localUi.update('account:$account', (r) => r['drafts'] = snapshot);
      if (ticket == _accountEpoch && !_disposed && write == _draftWrite) {
        if (revision == _draftRevision) _draftDirty = false;
        draftFailure = false;
      }
    } catch (_) {
      if (ticket == _accountEpoch && !_disposed && write == _draftWrite) draftFailure = true;
    } finally {
      if (ticket == _accountEpoch && !_disposed && write == _draftWrite) {
        draftSaving = false;
        if (notify) _emit();
      }
    }
  }

  final ValueNotifier<int> draftListenable = ValueNotifier<int>(0);
  final ValueNotifier<int> draftLengthListenable = ValueNotifier<int>(0);
  final ValueNotifier<bool> draftHasContentListenable = ValueNotifier<bool>(false);
  final _details = <String, KnowledgeNote>{};
  final _relatedByNote = <String, List<NoteSourceReference>>{};
  final _loadingNotes = <String>{};
  final _noteFailures = <String, ProductFailure>{};
  final _noteSequences = <String, int>{};
  final _proposalConflicts = <String>{};
  int _epoch = 0, _reloadSequence = 0, _searchSequence = 0, _detailSequence = 0, _graphSequence = 0, _pollCount = 0;
  bool _foreground = true, _disposed = false, _polling = false;
  Timer? _pollTimer;
  int get scope => _epoch;
  KnowledgeProject? get selected => projects.where((p) => p.id == selectedProjectId).firstOrNull;
  NoteDraft get draft => _drafts.putIfAbsent(selectedProjectId ?? '', NoteDraft.new);
  bool get coolingDown => retryAt != null && DateTime.now().isBefore(retryAt!);
  bool get proposalConflict => detail != null && _proposalConflicts.contains(detail!.id);
  bool hasProposalConflict(String id) => _proposalConflicts.contains(id);
  KnowledgeNote? detailFor(String id) => _details[id] ?? (detail?.id == id ? detail : null);
  List<NoteSourceReference> relatedFor(String id) => _relatedByNote[id] ?? (detail?.id == id ? related : const []);
  bool isDetailLoading(String id) => _loadingNotes.contains(id);
  ProductFailure? detailFailureFor(String id) => _noteFailures[id];
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  bool _valid(int ticket) => !_disposed && ticket == _epoch && accountId != null;
  ProductFailure _error(Object error) {
    final value = ProductFailure.from(error);
    if (value.kind == FailureKind.quota && value.retryAfter != null) {
      retryAt = DateTime.now().add(value.retryAfter!);
      _retryWake?.cancel();
      _retryWake = Timer(value.retryAfter!, _emit);
    }
    if (value.kind == FailureKind.unauthorized) onUnauthorized?.call();
    return value;
  }

  void clear() {
    unawaited(_flushDraft(notify: false));
    _draftTimer?.cancel();
    _accountEpoch++;
    _draftRevision++;
    draftsReady = false;
    draftFailure = draftSaving = _draftDirty = false;
    _epoch++;
    _reloadSequence++;
    _searchSequence++;
    _detailSequence++;
    _graphSequence++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _polling = false;
    accountId = null;
    selectedProjectId = null;
    projects = const [];
    notes = const [];
    detail = null;
    related = const [];
    graph = const KnowledgeGraph();
    results = null;
    query = '';
    _drafts.clear();
    _syncDraftSignals(external: true);
    _details.clear();
    _relatedByNote.clear();
    _loadingNotes.clear();
    _noteFailures.clear();
    _noteSequences.clear();
    _proposalConflicts.clear();
    projectDraft = '';
    projectDraftId = null;
    _notesVersion = 0;
    pendingAttempt = null;
    failure = null;
    attemptFailure = null;
    detailFailure = null;
    graphFailure = null;
    searchFailure = null;
    loading = false;
    busy = false;
    searching = false;
    graphLoading = false;
    detailLoading = false;
    _retryWake?.cancel();
    knowledgeRevision = 0;
    retryAt = null;
    stillProcessing = false;
    _emit();
  }

  Future<CreateAttempt?> _readAttemptSafely(String id, int ticket) async {
    try {
      return await attempts.read(id);
    } catch (_) {
      // Recover cleanly from corrupt/unreadable persisted attempt records,
      // fenced to the current account epoch so stale reads never clear newer state.
      if (_valid(ticket)) unawaited(attempts.clear(id).catchError((Object _) {}));
      return null;
    }
  }

  Future<void> openAccount(String id) async {
    clear();
    accountId = id;
    final ticket = _epoch;
    loading = true;
    _emit();
    try {
      // Load device presentation data alongside the account requests.
      final draftsFuture = restoreDrafts();
      final attemptFuture = _readAttemptSafely(id, ticket);
      final projectsFuture = repository.projects(id);
      final list = await projectsFuture;
      final restored = await attemptFuture;
      await draftsFuture;
      if (!_valid(ticket)) return;
      projects = List.unmodifiable(list);
      final general = projects.where((p) => p.isGeneral).firstOrNull;
      if (general == null) throw const ProductFailure(FailureKind.unavailable);
      pendingAttempt = restored;
      if (restored != null) _hydrateAttemptDraft(restored, general.id);
      await selectProject(general.id);
    } catch (error) {
      if (_valid(ticket)) {
        failure = _error(error);
        loading = false;
        _emit();
      }
    }
  }

  void _hydrateAttemptDraft(CreateAttempt attempt, String generalId) {
    final targetId = projects.any((p) => p.id == attempt.projectId) ? attempt.projectId : generalId;
    final restored = _drafts.putIfAbsent(targetId, NoteDraft.new);
    restored.title = attempt.title ?? '';
    restored.titleVisible = restored.titleVisible || restored.title.isNotEmpty;
    restored.content = attempt.content;
  }

  Future<void> selectProject(String id) async {
    if (accountId == null || !projects.any((p) => p.id == id)) return;
    _epoch++;
    _reloadSequence++;
    _searchSequence++;
    _detailSequence++;
    _graphSequence++;
    _pollTimer?.cancel();
    _polling = false;
    _pollCount = 0;
    selectedProjectId = id;
    _syncDraftSignals(external: true);
    notes = const [];
    results = null;
    query = '';
    detail = null;
    related = const [];
    _details.clear();
    _relatedByNote.clear();
    _loadingNotes.clear();
    _noteFailures.clear();
    _noteSequences.clear();
    _proposalConflicts.clear();
    graph = const KnowledgeGraph();
    failure = null;
    detailFailure = null;
    searchFailure = null;
    graphFailure = null;
    searching = false;
    graphLoading = false;
    detailLoading = false;
    busy = false;
    stillProcessing = false;
    await reload();
  }

  Future<void> retryWorkspace() async {
    final account = accountId;
    if (account == null) return;
    if (selectedProjectId == null) {
      await openAccount(account);
    } else {
      await reload();
    }
  }

  Future<void> reload() async {
    final account = accountId, project = selectedProjectId, ticket = _epoch, seq = ++_reloadSequence;
    if (account == null || project == null) return;
    final version = _notesVersion;
    loading = true;
    stillProcessing = false;
    failure = null;
    _emit();
    try {
      final list = await repository.notes(account, project);
      if (!_valid(ticket) || seq != _reloadSequence) return;
      if (version != _notesVersion) return;
      notes = List.unmodifiable(list);
      for (final note in notes) {
        if (_details.containsKey(note.id) && !_keepCurrent(_details[note.id]!, note)) {
          _details[note.id] = note;
        }
        if (detail?.id == note.id && !_keepCurrent(detail!, note)) {
          detail = note;
        }
      }
      _pollCount = 0;
      _schedulePoll();
    } catch (error) {
      if (_valid(ticket) && seq == _reloadSequence) failure = _error(error);
    } finally {
      if (_valid(ticket) && seq == _reloadSequence) {
        loading = false;
        _emit();
      }
    }
  }

  void _syncDraftSignals({required bool external}) {
    if (_disposed) return;
    final content = _drafts[selectedProjectId]?.content ?? '';
    draftLengthListenable.value = content.length;
    final hasContent = content.trim().isNotEmpty;
    if (draftHasContentListenable.value != hasContent) {
      draftHasContentListenable.value = hasContent;
    }
    if (external) draftListenable.value++;
  }

  void updateDraft({String? title, String? content, bool? titleVisible, Set<String>? tagIds, bool fromInput = false}) {
    if (_disposed || busy || pendingAttempt != null || !draftsReady) return;
    final current = draft;
    final sameTitle = title == null || title == current.title;
    final sameContent = content == null || content == current.content;
    final sameVisibility = titleVisible == null || titleVisible == current.titleVisible;
    final sameTags = tagIds == null || setEquals(tagIds, current.tagIds);
    if (sameTitle && sameContent && sameVisibility && sameTags) return;
    current.title = title ?? current.title;
    current.content = content ?? current.content;
    current.titleVisible = titleVisible ?? current.titleVisible;
    if (tagIds != null) current.tagIds = Set.of(tagIds);
    _draftDirty = true;
    _draftRevision++;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 350), () => unawaited(flushDraft()));
    _syncDraftSignals(external: !fromInput || !sameVisibility || !sameTags);
  }

  ProductFailure? _validate(String content, String? title) {
    if (content.trim().isEmpty || content.trim().runes.length > 100000) {
      return const ProductFailure(FailureKind.validation, field: 'content');
    }
    if ((title?.runes.length ?? 0) > 240) return const ProductFailure(FailureKind.validation, field: 'title');
    return null;
  }

  Future<KnowledgeNote?> save() async {
    final account = accountId, project = selectedProjectId, ticket = _epoch;
    final accountTicket = _accountEpoch;
    if (account == null || project == null || busy || coolingDown || !draftsReady) return null;
    final title = draft.title.trim().isEmpty ? null : draft.title.trim();
    final attempt =
        pendingAttempt ??
        CreateAttempt(
          accountId: account,
          projectId: project,
          key: newId(),
          content: draft.content.trim(),
          title: title,
        );
    if (attempt.projectId != project) {
      failure = const ProductFailure(FailureKind.conflict);
      _emit();
      return null;
    }
    failure = _validate(attempt.content, attempt.title);
    if (failure != null) {
      if (pendingAttempt != null) attemptFailure = failure;
      _emit();
      return null;
    }
    busy = true;
    attemptFailure = null;
    _emit();
    try {
      pendingAttempt = attempt;
      await attempts.write(attempt);
      if (!_valid(ticket)) return null;
      final saved = await repository.createNote(attempt);
      if (!_valid(ticket)) return null;
      _upsert(saved);
      // Keep the idempotency key until the draft and tags are reconciled.
      _draftTimer?.cancel();
      final selectedTags = draft.tagIds.toList();
      final remainingDrafts = {
        for (final entry in _drafts.entries)
          if (entry.key != project) entry.key: entry.value.toJson(),
      };
      final wasDirty = _draftDirty;
      final revision = ++_draftRevision;
      _draftDirty = false;
      try {
        await localUi.update('account:$account', (record) {
          record['drafts'] = remainingDrafts;
          if (selectedTags.isNotEmpty) {
            final assignments = record['note_tags'] is Map
                ? Map<String, Object?>.from(record['note_tags'] as Map)
                : <String, Object?>{};
            assignments[saved.id] = selectedTags;
            record['note_tags'] = assignments;
          }
        });
      } catch (_) {
        if (!_disposed && accountTicket == _accountEpoch && revision == _draftRevision) {
          _draftDirty = wasDirty;
        }
        rethrow;
      }
      if (selectedTags.isNotEmpty) {
        onNoteSavedWithTags?.call(account, saved.id, selectedTags);
      }
      if (_disposed || accountTicket != _accountEpoch || !identical(pendingAttempt, attempt)) return null;
      pendingAttempt = null;
      attemptFailure = null;
      _drafts.remove(project);
      draftFailure = false;
      _syncDraftSignals(external: true);
      if (!_valid(ticket)) _emit();
      try {
        await attempts.clear(account);
      } catch (_) {
        /* Confirmed server write must not become a UI save failure. */
      }
      if (!_valid(ticket)) return null;
      _pollCount = 0;
      _schedulePoll();
      return saved;
    } catch (error) {
      if (_valid(ticket)) {
        failure = _error(error);
        attemptFailure = failure;
      }
      return null;
    } finally {
      if (_valid(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  bool get canReviewFailedAttempt {
    final attempt = pendingAttempt;
    if (attempt == null) return false;
    if (!projects.any((p) => p.id == attempt.projectId)) return true;
    if (attempt.projectId != selectedProjectId) return false;
    final kind = attemptFailure?.kind;
    return kind == FailureKind.validation ||
        kind == FailureKind.tooLarge ||
        kind == FailureKind.gone ||
        kind == FailureKind.conflict ||
        kind == FailureKind.notFound;
  }

  Future<void> reviewFailedAttempt() async {
    if (!canReviewFailedAttempt || busy || accountId == null) return;
    final account = accountId!, ticket = _epoch;
    busy = true;
    _emit();
    try {
      await attempts.clear(account);
    } catch (_) {
      /* Clear in-memory lock even if local attempt storage delete fails. */
    }
    if (!_valid(ticket)) return;
    pendingAttempt = null;
    attemptFailure = null;
    failure = null;
    busy = false;
    _emit();
  }

  bool _keepCurrent(KnowledgeNote current, KnowledgeNote incoming) =>
      current.generation > incoming.generation ||
      (current.generation == incoming.generation &&
          (current.updatedAt.isAfter(incoming.updatedAt) ||
              (!current.processing.pending &&
                  current.processing != ProcessingState.unknown &&
                  incoming.processing.pending)));
  void _upsert(KnowledgeNote note) {
    final current = _details[note.id] ?? notes.where((n) => n.id == note.id).firstOrNull;
    if (current != null && _keepCurrent(current, note)) return;
    _notesVersion++;
    if (note.projectId != selectedProjectId) return;
    notes = List.unmodifiable(
      [note, ...notes.where((n) => n.id != note.id)]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
    );
    if (_details.containsKey(note.id)) _details[note.id] = note;
    if (detail?.id == note.id) detail = note;
  }

  Future<void> openNote(String id) async {
    final account = accountId, ticket = _epoch, seq = ++_detailSequence;
    if (account == null) return;
    final noteSeq = (_noteSequences[id] ?? 0) + 1;
    _noteSequences[id] = noteSeq;
    detail = _details[id];
    related = _relatedByNote[id] ?? const [];
    detailLoading = true;
    detailFailure = null;
    _loadingNotes.add(id);
    _noteFailures.remove(id);
    _proposalConflicts.remove(id);
    _emit();
    try {
      final note = await repository.readNote(account, id);
      if (!_valid(ticket) || _noteSequences[id] != noteSeq) return;
      if (note.projectId != selectedProjectId) throw const ProductFailure(FailureKind.notFound);
      final known = notes.where((n) => n.id == note.id).firstOrNull;
      final resolved = known != null && _keepCurrent(known, note) ? known : note;
      _details[id] = resolved;
      if (seq == _detailSequence) detail = resolved;
      _upsert(resolved);
      _schedulePoll();
      final links = await repository.related(account, id);
      if (_valid(ticket) && _noteSequences[id] == noteSeq) {
        final immutableLinks = List<NoteSourceReference>.unmodifiable(links);
        _relatedByNote[id] = immutableLinks;
        if (seq == _detailSequence) related = immutableLinks;
      }
    } catch (error) {
      if (_valid(ticket) && _noteSequences[id] == noteSeq) {
        final problem = _error(error);
        if (problem.kind == FailureKind.notFound) {
          _details.remove(id);
          _relatedByNote.remove(id);
          _proposalConflicts.remove(id);
          if (detail?.id == id) {
            detail = null;
            related = const [];
          }
          if (notes.any((n) => n.id == id)) {
            _notesVersion++;
            notes = notes.where((n) => n.id != id).toList();
            _invalidateKnowledge();
          }
        }
        _noteFailures[id] = problem;
        if (seq == _detailSequence) detailFailure = problem;
      }
    } finally {
      if (_valid(ticket) && _noteSequences[id] == noteSeq) {
        _loadingNotes.remove(id);
        if (seq == _detailSequence) detailLoading = false;
        _emit();
      }
    }
  }

  Future<bool> _noteMutation(
    Future<KnowledgeNote> Function(String account, KnowledgeNote note) action, {
    String? noteId,
    bool invalidatesKnowledge = true,
  }) async {
    final account = accountId, note = noteId != null ? detailFor(noteId) : detail, ticket = _epoch;
    if (account == null || note == null || busy || coolingDown) return false;
    busy = true;
    detailFailure = null;
    _noteFailures.remove(note.id);
    _proposalConflicts.remove(note.id);
    _emit();
    try {
      final next = await action(account, note);
      if (!_valid(ticket)) return false;
      _upsert(next);

      if (invalidatesKnowledge ||
          next.content != note.content ||
          next.generation != note.generation ||
          !listEquals(next.concepts, note.concepts)) {
        _invalidateKnowledge();
        unawaited(_refreshRelated(noteId: next.id));
      }
      _pollCount = 0;
      _schedulePoll();
      return true;
    } catch (error) {
      if (_valid(ticket)) {
        final problem = _error(error);
        detailFailure = problem;
        _noteFailures[note.id] = problem;
        if (problem.kind == FailureKind.conflict) {
          try {
            final fresh = await repository.readNote(account, note.id);
            if (_valid(ticket)) {
              _details[fresh.id] = fresh;
              _upsert(fresh);

              _proposalConflicts.add(fresh.id);
            }
          } catch (_) {
            /* Keep original conflict and require an explicit reload. */
          }
        }
      }
      return false;
    } finally {
      if (_valid(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  Future<bool> edit(NotePatch patch, {String? noteId}) async {
    final content = patch.content;
    if (patch.fields.isEmpty ||
        (content != null && _validate(content, patch.title) != null) ||
        ((patch.title?.runes.length ?? 0) > 240)) {
      detailFailure = const ProductFailure(FailureKind.validation);
      final targetId = noteId ?? detail?.id;
      if (targetId != null) _noteFailures[targetId] = detailFailure!;
      _emit();
      return false;
    }
    return _noteMutation((account, note) => repository.updateNote(account, note.id, patch), noteId: noteId);
  }

  Future<bool> refine(RefinementAction action, {String? reviewedNoteId, int? expectedGeneration}) =>
      _noteMutation((account, note) {
        if (reviewedNoteId != null && reviewedNoteId != note.id) throw const ProductFailure(FailureKind.conflict);
        return repository.refine(account, note.id, expectedGeneration ?? note.generation, action);
      }, noteId: reviewedNoteId);
  bool get supportsFavorite => repository is FavoriteNotesRepository;

  Future<bool> setFavorite(bool value, {required String reviewedNoteId}) => _noteMutation(
    (account, note) {
      final capability = repository;
      if (capability is! FavoriteNotesRepository) {
        throw const ProductFailure(FailureKind.unavailable);
      }
      return (capability as FavoriteNotesRepository).setFavorite(account, note.id, value);
    },
    noteId: reviewedNoteId,
    invalidatesKnowledge: false,
  );

  void acceptCommittedChange(String id, KnowledgeNote? note) {
    if (_disposed || accountId == null) return;
    if (note == null) {
      _removeNote(id);
    } else {
      _upsert(note);
    }
    _invalidateKnowledge();
    if (detail != null) unawaited(_refreshRelated());
    _schedulePoll();
    _emit();
  }

  Future<bool> retryProcessing({String? noteId}) =>
      _noteMutation((account, note) => repository.retryProcessing(account, note.id), noteId: noteId);
  void _invalidateKnowledge({bool clearSearch = true}) {
    knowledgeRevision++;
    if (clearSearch) {
      results = null;
      searchFailure = null;
      searching = false;
      _searchSequence++;
    }
    graph = const KnowledgeGraph();
    graphLoading = false;
    related = const [];
    _relatedByNote.clear();
    _graphSequence++;
  }

  void _removeNote(String id) {
    _notesVersion++;
    notes = List.unmodifiable(notes.where((note) => note.id != id));
    _details.remove(id);
    _relatedByNote.remove(id);
    _loadingNotes.remove(id);
    _noteFailures.remove(id);
    _proposalConflicts.remove(id);
    _noteSequences[id] = (_noteSequences[id] ?? 0) + 1;
    if (detail?.id == id) {
      detail = null;
      detailLoading = false;
    }
  }

  Future<bool> deleteNote({String? noteId}) async {
    final account = accountId, note = noteId != null ? detailFor(noteId) : detail, ticket = _epoch;
    if (account == null || note == null || busy || coolingDown) return false;
    busy = true;
    detailFailure = null;
    _noteFailures.remove(note.id);
    _emit();
    try {
      await repository.deleteNote(account, note.id);
      if (!_valid(ticket)) return false;
      _removeNote(note.id);
      onNoteDeleted?.call(note.id);
      _invalidateKnowledge();
      return true;
    } catch (error) {
      if (_valid(ticket)) {
        final problem = _error(error);
        detailFailure = problem;
        _noteFailures[note.id] = problem;
      }
      return false;
    } finally {
      if (_valid(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  Future<void> search(String value) async {
    final account = accountId, project = selectedProjectId, ticket = _epoch;
    if (account == null || project == null || coolingDown) return;
    final seq = ++_searchSequence;
    query = value;
    results = null;
    searchFailure = null;
    if (value.trim().isEmpty) {
      searching = false;
      _emit();
      return;
    }
    if (value.trim().runes.length > 4000) {
      searching = false;
      searchFailure = const ProductFailure(FailureKind.validation);
      _emit();
      return;
    }
    searching = true;
    _emit();
    try {
      final found = await repository.search(account, project, value.trim());
      if (_valid(ticket) && seq == _searchSequence && query == value) {
        results = List.unmodifiable(found);
      }
    } catch (error) {
      if (_valid(ticket) && seq == _searchSequence && query == value) {
        searchFailure = _error(error);
      }
    } finally {
      if (_valid(ticket) && seq == _searchSequence) {
        searching = false;
        _emit();
      }
    }
  }

  Future<void> loadGraph() async {
    final account = accountId, project = selectedProjectId, ticket = _epoch, seq = ++_graphSequence;
    if (account == null || project == null) return;
    graph = const KnowledgeGraph();
    graphLoading = true;
    graphFailure = null;
    _emit();
    try {
      final loaded = await repository.graph(account, project);
      if (_valid(ticket) && seq == _graphSequence) graph = loaded;
    } catch (error) {
      if (_valid(ticket) && seq == _graphSequence) graphFailure = _error(error);
    } finally {
      if (_valid(ticket) && seq == _graphSequence) {
        graphLoading = false;
        _emit();
      }
    }
  }

  Future<bool> saveProject(String name, {String? id}) async {
    final account = accountId, ticket = _epoch;
    if (account == null || busy) return false;
    if (name.trim().isEmpty || name.runes.length > 120) {
      failure = const ProductFailure(FailureKind.validation);
      _emit();
      return false;
    }
    projectDraft = name;
    projectDraftId = id;
    busy = true;
    failure = null;
    _emit();
    try {
      final saved = id == null
          ? await repository.createProject(account, name.trim())
          : await repository.renameProject(account, id, name.trim());
      if (!_valid(ticket)) return false;
      projectDraft = '';
      projectDraftId = null;
      projects = List.unmodifiable(
        id == null
            ? [
                for (final p in projects)
                  if (p.id != saved.id) p,
                saved,
              ]
            : [for (final p in projects) p.id == saved.id ? saved : p],
      );
      if (id == null) await selectProject(saved.id);
      return true;
    } catch (error) {
      if (_valid(ticket)) {
        failure = _error(error);
        if (id == null && failure?.kind == FailureKind.uncertain) {
          try {
            final refreshed = await repository.projects(account);
            if (_valid(ticket)) projects = List.unmodifiable(refreshed);
          } catch (_) {
            /* Keep the original uncertainty; no automatic create retry. */
          }
        }
      }
      return false;
    } finally {
      if (_valid(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  Future<bool> deleteProject() async {
    final account = accountId, project = selected, ticket = _epoch;
    if (account == null || project == null || project.isGeneral || busy) return false;
    busy = true;
    failure = null;
    _emit();
    try {
      await repository.deleteProject(account, project.id);
      if (!_valid(ticket)) return false;
      projects = projects.where((p) => p.id != project.id).toList();
      if (_drafts.remove(project.id) != null && draftsReady) {
        _draftDirty = true;
        _draftRevision++;
        unawaited(flushDraft());
      }
      _syncDraftSignals(external: true);
      if (pendingAttempt?.projectId == project.id) {
        pendingAttempt = null;
        attemptFailure = null;
        try {
          await attempts.clear(account);
        } catch (_) {
          /* Best-effort attempt cleanup after project deletion. */
        }
        if (!_valid(ticket)) return false;
      }
      final general = projects.where((p) => p.isGeneral).firstOrNull;
      if (general != null) await selectProject(general.id);
      return true;
    } catch (error) {
      if (_valid(ticket)) failure = _error(error);
      return false;
    } finally {
      if (_valid(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  Future<void> _refreshRelated({String? noteId}) async {
    final account = accountId, note = noteId != null ? detailFor(noteId) : detail, ticket = _epoch;
    if (account == null || note == null || note.processing != ProcessingState.completed) return;
    try {
      final links = await repository.related(account, note.id);
      final current = detailFor(note.id);
      if (_valid(ticket) && current?.id == note.id && current?.generation == note.generation) {
        final immutableLinks = List<NoteSourceReference>.unmodifiable(links);
        _relatedByNote[note.id] = immutableLinks;
        if (detail?.id == note.id) related = immutableLinks;
        _emit();
      }
    } catch (error) {
      if (_valid(ticket)) {
        final problem = _error(error);
        _noteFailures[note.id] = problem;
        if (detail?.id == note.id) detailFailure = problem;
        _emit();
      }
    }
  }

  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (value && accountId != null) {
      _pollCount = 0;
      unawaited(reload());
    }
  }

  void _schedulePoll() {
    if (_disposed || !_foreground || _polling || _pollTimer != null || !notes.any((n) => n.processing.pending)) return;
    if (_pollCount >= maxPolls) {
      stillProcessing = true;
      return;
    }
    final multiplier = 1 << (_pollCount ~/ 2).clamp(0, 3);
    _pollTimer = Timer(pollInterval * multiplier, () {
      _pollTimer = null;
      unawaited(pollNow());
    });
  }

  Future<void> pollNow() async {
    final account = accountId, ticket = _epoch;
    if (account == null || !_foreground || _polling) return;
    _pollTimer?.cancel();
    _pollTimer = null;
    _polling = true;
    _pollCount++;
    var keepPolling = true;
    try {
      for (final note in notes.where((n) => n.processing.pending).toList()) {
        if (!notes.any((current) => current.id == note.id)) continue;
        final sequence = _noteSequences[note.id];
        try {
          final next = await repository.readNote(account, note.id);
          if (!_valid(ticket) || !_foreground) return;
          if (sequence != _noteSequences[note.id]) continue;
          _upsert(next);
          if (!next.processing.pending) {
            _invalidateKnowledge(clearSearch: false);
            unawaited(_refreshRelated(noteId: next.id));
            if (detail != null && detail!.id != next.id) {
              unawaited(_refreshRelated(noteId: detail!.id));
            }
          }
        } catch (error) {
          if (!_valid(ticket) || !_foreground) return;
          if (sequence != _noteSequences[note.id]) continue;
          final problem = _error(error);
          if (problem.kind == FailureKind.notFound) {
            _removeNote(note.id);
            _invalidateKnowledge(clearSearch: false);
          } else if (problem.kind == FailureKind.uncertain || problem.kind == FailureKind.unavailable) {
            // Transient poll failure: stop this cycle cleanly and allow the
            // bounded exponential backoff schedule to retry without flashing
            // a global workspace banner across unrelated tabs.
            break;
          } else {
            // Non-transient failure (unauthorized, forbidden, quota, etc.):
            // halt polling so we never hammer rate-limited or forbidden endpoints.
            failure = problem;
            keepPolling = false;
            break;
          }
        }
      }
    } finally {
      if (_valid(ticket)) {
        _polling = false;
        if (keepPolling) _schedulePoll();
        _emit();
      }
    }
  }

  @override
  void dispose() {
    unawaited(_flushDraft(notify: false));
    _draftTimer?.cancel();
    _disposed = true;
    _retryWake?.cancel();
    _epoch++;
    _pollTimer?.cancel();
    draftListenable.dispose();
    draftLengthListenable.dispose();
    draftHasContentListenable.dispose();
    super.dispose();
  }
}
