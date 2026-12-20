import '../../core/widgets/smart_text.dart';
import '../../core/widgets/smart_input.dart';

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../../app/product_runtime.dart';
import '../../app/product_state_providers.dart';
import '../../app/providers.dart';
import '../../core/format.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/redesign_segments.dart';
import '../../data/files/attachment_store.dart';
import '../../data/ids.dart';
import '../../data/product/models.dart';
import '../../l10n/localizations.dart';
import 'idea_card.dart';
import 'local_voice_controller.dart';
import 'note_share.dart';
import 'note_undo_controller.dart';
import 'note_undo_feedback.dart';
import 'notes_screen.dart' show rdNoteTitle;
import 'product_widgets.dart';
import 'tag_picker.dart';
import 'voice_clip_card.dart';
import 'word_diff.dart';
import '../account/redesign_auth_field.dart';

String rdNoteTimestamp(BuildContext context, DateTime timestamp) {
  final date = timestamp.toLocal(), now = DateTime.now(), l = context.l10n;
  final today = date.year == now.year && date.month == now.month && date.day == now.day;
  return '${today ? l.rdToday : Fmt.date(l, date)} · ${Fmt.time(l, date)}';
}

enum _NoteAction { edit, reprocess, pin, share, delete }

enum _DiffMode { before, after, changes }

class ProductNoteScreen extends ConsumerStatefulWidget {
  const ProductNoteScreen({super.key, required this.id});
  final String id;
  @override
  ConsumerState<ProductNoteScreen> createState() => _ProductNoteScreenState();
}

class _ProductNoteScreenState extends ConsumerState<ProductNoteScreen> {
  final _scroll = ScrollController();
  bool _scrolled = false, _sharing = false;
  String? _transcribingClipId;
  int _clipChunkDone = 0, _clipChunkTotal = 0;
  _DiffMode _mode = _DiffMode.changes;
  String? _before, _after;
  List<WordChange> _changes = const [];
  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final value = _scroll.offset > 40;
      if (value != _scrolled) setState(() => _scrolled = value);
    });
    _open();
  }

  void _open() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) ref.read(productRuntimeProvider).workspace.openNote(widget.id);
  });
  @override
  void didUpdateWidget(ProductNoteScreen old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      _mode = _DiffMode.changes;
      _open();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _tags(ProductRuntime r, KnowledgeNote n) async {
    final scope = r.workspace.scope;
    final selected = await pickNoteTags(context, r.tags, r.tags.forNote(n.id).map((t) => t.id).toSet());
    if (mounted && widget.id == n.id && scope == r.workspace.scope && selected != null) {
      await r.tags.assign(n.id, selected);
    }
  }

  static String _inferAudioMime(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    return switch (ext) {
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'aac' => 'audio/aac',
      'ogg' => 'audio/ogg',
      'flac' => 'audio/flac',
      'webm' => 'audio/webm',
      _ => 'audio/m4a',
    };
  }

  Future<void> _addAudio(ProductRuntime r, KnowledgeNote n) async {
    final l = context.l10n;
    final choice = await rdSheet<String>(
      context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(child: RdText(l.rdAddAudio, size: 21, height: 1.25, weight: FontWeight.w600, serif: true)),
              RdIconButton('x', label: l.rdCancel, onPressed: () => Navigator.of(context).pop()),
            ],
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: const RdIcon('mic'),
            title: RdText(l.rdRecordVoiceMemo, weight: FontWeight.w600),
            onTap: () => Navigator.of(context).pop('record'),
          ),
          const Divider(height: 2),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: const RdIcon('wave'),
            title: RdText(l.rdImportAudioFile, weight: FontWeight.w600),
            onTap: () => Navigator.of(context).pop('import'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || widget.id != n.id) return;
    if (choice == 'import') {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['m4a', 'mp3', 'wav', 'aac', 'ogg', 'flac', 'webm'],
      );
      if (picked.isEmpty || !mounted) return;
      final file = picked.first;
      if (file.path == null) return;
      await r.voice.attachToNote(
        noteId: n.id,
        sourcePath: file.path!,
        name: file.name,
        mimeType: _inferAudioMime(file.name),
      );
    } else if (choice == 'record') {
      await rdSheet<void>(
        context,
        child: _NoteRecordSheet(
          permission: ref.read(microphonePermissionProvider),
          attachments: ref.read(attachmentStoreProvider),
          createRecorder: ref.read(audioRecorderFactoryProvider),
          onSaved: (path, durationMs) async {
            final name = 'Voice memo ${TimeOfDay.now().format(context)}';
            await r.voice.attachToNote(
              noteId: n.id,
              sourcePath: path,
              name: name,
              mimeType: 'audio/m4a',
              durationMs: durationMs,
            );
          },
        ),
      );
    }
  }

  Future<void> _transcribeNoteClip(ProductRuntime r, KnowledgeNote n, LocalVoiceClip clip) async {
    if (_transcribingClipId != null) return;
    final stt = ref.read(laptopSttSettingsProvider);
    final accountId = r.workspace.accountId;
    if (!stt.enabled && accountId == null) return;
    final l = context.l10n;
    setState(() {
      _transcribingClipId = clip.id;
      _clipChunkDone = 0;
      _clipChunkTotal = 0;
    });
    try {
      final recorded = RecordedClip(clip.path, clip.mimeType, Duration(milliseconds: clip.durationMs));
      final text = stt.enabled
          ? await ref.read(laptopSttClientProvider).transcribeFile(
              stt.url,
              recorded,
              mode: 'hybrid',
              token: stt.token,
              onProgress: (done, total, _) {
                if (mounted) {
                  setState(() {
                    _clipChunkDone = done;
                    _clipChunkTotal = total;
                  });
                }
              },
            )
          : await r.repository.transcribe(accountId!, recorded);
      if (!mounted) return;
      final trimmed = text.trim();
      if (trimmed.isEmpty) return;
      final existing = (r.workspace.detailFor(n.id)?.content ?? n.content).trim();
      final nextContent = existing.isEmpty || existing == l.rdVoiceNotePlaceholder
          ? trimmed
          : '$existing\n\n$trimmed';
      final ok = await r.workspace.edit(NotePatch(content: nextContent), noteId: n.id);
      if (!mounted) return;
      if (ok) {
        await r.voice.markTranscribed(clip.id);
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: RdText(l.rdTranscriptAdded), behavior: SnackBarBehavior.floating));
        }
      }
    } catch (error) {
      if (!mounted) return;
      final msg = error is FormatException
          ? error.message
          : (stt.enabled ? 'Audio transcription failed. Check laptop STT server & pairing token.' : l.rdErr);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: RdText(msg), behavior: SnackBarBehavior.floating));
    } finally {
      if (mounted) {
        setState(() {
          _transcribingClipId = null;
          _clipChunkDone = 0;
          _clipChunkTotal = 0;
        });
      }
    }
  }

  Future<void> _apply(ProductRuntime r, KnowledgeNote n) async {
    final scope = r.workspace.scope;
    final action = await r.undo.queue(n, UndoNoteKind.apply);
    if (action != null && mounted && scope == r.workspace.scope && widget.id == n.id) {
      showNoteUndo(context, r, action);
    }
  }

  Future<void> _delete(ProductRuntime r, KnowledgeNote n) async {
    final l = context.l10n, scope = r.workspace.scope;
    final yes = await rdConfirm(context, title: l.rdDelq, message: l.rdDelb, confirm: l.rdDel, danger: true);
    if (!yes || !mounted || widget.id != n.id || scope != r.workspace.scope || r.workspace.coolingDown) return;
    final action = await r.undo.queue(n, UndoNoteKind.delete);
    if (action != null && mounted && widget.id == n.id && scope == r.workspace.scope) {
      showNoteUndo(context, r, action);
      context.go('/notes');
    }
  }

  Future<void> _share(ProductRuntime r, KnowledgeNote n) async {
    if (_sharing) return;
    setState(() => _sharing = true);
    final scope = r.workspace.scope;
    try {
      final sharing = ref.read(noteSharingProvider);
      final bytes = await noteCardPng(
        context,
        title: rdNoteTitle(context, n.title, n.content),
        content: n.content,
        timestamp: rdNoteTimestamp(context, n.createdAt),
        tags: r.tags.forNote(n.id).map((t) => t.label).toList(),
      );
      if (!mounted || widget.id != n.id || scope != r.workspace.scope) return;
      await sharing.share(bytes, filename: 'fikrah-note-${newId()}.png', mime: 'image/png');
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: SmartText(context.l10n.rdShareFailed)));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _menu(ProductRuntime r, KnowledgeNote n) async {
    final l = context.l10n, w = r.workspace, scope = r.workspace.scope;
    final pending = r.undo.forNote(n.id) != null;
    final locked = w.busy || w.coolingDown;
    final action = await rdSheet<_NoteAction>(
      context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MenuItem(icon: 'file', label: l.productEditNote, value: _NoteAction.edit, enabled: !pending && !locked),
          _MenuItem(
            icon: 're',
            label: l.rdReana,
            value: _NoteAction.reprocess,
            enabled: !pending && !locked && !n.processing.pending,
          ),
          if (r.workspace.supportsFavorite)
            _MenuItem(
              icon: 'pin',
              label: n.isFavorite ? l.rdUnpin : l.rdPin,
              value: _NoteAction.pin,
              enabled: !pending && !locked,
            ),
          if (ref.read(noteSharingProvider).available)
            _MenuItem(icon: 'share', label: l.rdShare, value: _NoteAction.share, enabled: !_sharing),
          const Divider(height: 16),
          _MenuItem(
            icon: 'del',
            label: l.rdDel,
            value: _NoteAction.delete,
            danger: true,
            enabled: !pending && !r.undo.loading && !locked,
          ),
        ],
      ),
    );
    if (!mounted || action == null || widget.id != n.id || scope != w.scope || w.detailFor(n.id) == null) return;
    if (action != _NoteAction.share && (w.busy || w.coolingDown)) return;
    switch (action) {
      case _NoteAction.edit:
        await rdSheet<void>(
          context,
          child: _NoteEditForm(runtime: r, note: n),
        );
      case _NoteAction.reprocess:
        await w.retryProcessing(noteId: n.id);
      case _NoteAction.pin:
        await r.workspace.setFavorite(!n.isFavorite, reviewedNoteId: n.id);
      case _NoteAction.share:
        await _share(r, n);
      case _NoteAction.delete:
        await _delete(r, n);
    }
  }

  Widget _proposal(BuildContext context, ProductRuntime r, KnowledgeNote n) {
    final l = context.l10n;
    if (_before != n.content || _after != n.proposal) {
      _before = n.content;
      _after = n.proposal;
      _changes = wordDiff(n.content, n.proposal!);
    }
    return RdCard(
      ai: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 6,
            children: [
              RdIcon('spark', color: context.rd.purple),
              RdText(l.rdAisug, size: 13, weight: FontWeight.w600, color: context.rd.purple),
            ],
          ),
          RdSegments(
            values: {_DiffMode.before: l.rdBefore, _DiffMode.after: l.rdAfter, _DiffMode.changes: l.rdChg},
            selected: _mode,
            onChanged: (value) => setState(() => _mode = value),
          ),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: _mode != _DiffMode.changes
                ? KeyedSubtree(
                    key: ValueKey(_mode),
                    child: RdText(_mode == _DiffMode.before ? n.content : n.proposal!, selectable: true),
                  )
                : SmartText.rich(
                    TextSpan(
                      style: RdTokens.style(context, height: 1.75),
                      children: [
                        for (final change in _changes)
                          if (change.kind == DiffKind.same)
                            TextSpan(text: change.text)
                          else
                            WidgetSpan(
                              alignment: PlaceholderAlignment.baseline,
                              baseline: TextBaseline.alphabetic,
                              child: Container(
                                margin: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 1),
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: change.kind == DiffKind.added ? context.rd.added : context.rd.removed,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  change.text.trim().isEmpty ? change.text : change.text.trim(),
                                  style: RdTokens.style(
                                    context,
                                    size: 14.5,
                                    height: 1.35,
                                    weight: change.kind == DiffKind.added ? FontWeight.w600 : FontWeight.w400,
                                    color: change.kind == DiffKind.added ? context.rd.addedText : context.rd.removedText,
                                  ).copyWith(
                                    decoration: change.kind == DiffKind.removed ? TextDecoration.lineThrough : null,
                                    decorationColor: context.rd.removedText,
                                    decorationThickness: 2.0,
                                  ),
                                ),
                              ),
                            ),
                      ],
                    ),
                    key: const ValueKey('refinement-proposal'),
                  ),
          ),
          const SizedBox(height: 12),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: RdButton(
                  l.rdApply,
                  key: const ValueKey('accept-proposal'),
                  loading: r.workspace.busy,
                  onPressed: r.undo.loading || r.workspace.busy || r.workspace.coolingDown ? null : () => _apply(r, n),
                ),
              ),
              RdButton(
                l.rdDismiss,
                primary: false,
                full: false,
                onPressed: r.workspace.busy || r.workspace.coolingDown
                    ? null
                    : () => r.workspace.refine(
                        RefinementAction.reject,
                        reviewedNoteId: n.id,
                        expectedGeneration: n.generation,
                      ),
              ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: context.rd.purple,
                textStyle: RdTokens.style(context, size: 13.5, weight: FontWeight.w600),
                minimumSize: const Size(44, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: r.workspace.busy || r.workspace.coolingDown
                  ? null
                  : () => r.workspace.refine(
                      RefinementAction.regenerate,
                      reviewedNoteId: n.id,
                      expectedGeneration: n.generation,
                    ),
              child: SmartText(l.rdAnother),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ProductView(
    listenTo: (r) => [r.workspace, r.tags, r.undo, r.voice],
    builder: (context, r) {
      final w = r.workspace, l = context.l10n;
      final note = w.detailFor(widget.id);
      final loading = w.isDetailLoading(widget.id), failure = w.detailFailureFor(widget.id);
      final hidden = r.undo.hiddenIds;
      final relatedNotes = w.relatedFor(widget.id).where((n) => !hidden.contains(n.noteId)).toList();
      final title = note == null ? '' : rdNoteTitle(context, note.title, note.content);
      final pending = note == null ? null : r.undo.forNote(note.id);
      final optimistic = pending?.kind == UndoNoteKind.apply ? pending!.proposal : null;
      return RdPage(
        title: '',
        controller: _scroll,
        header: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 10),
              child: Row(
                children: [
                  RdIconButton(
                    'back',
                    key: const ValueKey('note-back'),
                    label: l.rdHome,
                    flip: true,
                    circled: true,
                    onPressed: () => context.canPop() ? context.pop() : context.go('/notes'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AnimatedOpacity(
                      opacity: _scrolled ? 1 : 0,
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      child: RdText(title, weight: FontWeight.w600, serif: true, lines: 1),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (note != null && w.supportsFavorite) ...[
                    AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: note.isFavorite
                            ? (context.rd.dark ? context.rd.limeBright : context.rd.lime)
                            : context.rd.surface,
                        border: Border.all(
                          color: note.isFavorite
                              ? (context.rd.dark ? context.rd.limeBright : context.rd.lime)
                              : context.rd.line,
                        ),
                      ),
                      child: RdIconButton(
                        'pin',
                        key: const ValueKey('note-pin'),
                        label: note.isFavorite ? l.rdUnpin : l.rdPin,
                        color: note.isFavorite ? context.rd.onLime : context.rd.muted,
                        onPressed: w.busy || w.coolingDown || pending != null
                            ? null
                            : () => w.setFavorite(!note.isFavorite, reviewedNoteId: note.id),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  RdIconButton(
                    'more',
                    key: const ValueKey('note-menu'),
                    label: l.rdNoteActions,
                    circled: true,
                    color: context.rd.muted,
                    onPressed: note == null ? null : () => _menu(r, note),
                  ),
                ],
              ),
            ),
            if (_sharing)
              LinearProgressIndicator(
                key: const ValueKey('note-share-progress'),
                minHeight: 2,
                color: context.rd.purple,
                backgroundColor: context.rd.purpleSoft,
              ),
          ],
        ),
        children: [
          if (loading) const Center(child: CircularProgressIndicator()),
          if (failure != null) ProductFailureView(failure, onRetry: () => w.openNote(widget.id)),
          NoteUndoFeedback(runtime: r),
          if (w.hasProposalConflict(widget.id))
            RdText(l.productTheCurrentProposalWasReloadedReviewItBefore, color: context.rd.red),
          if (note == null && !loading && failure == null)
            RdText(l.productThisNoteIsUnavailableInTheSelectedProject, color: context.rd.muted),
          if (note != null) ...[
            RdText(title, size: 27, height: 1.28, weight: FontWeight.w600, serif: true),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 14),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  RdText(rdNoteTimestamp(context, note.createdAt), size: 13, color: context.rd.muted),
                  if (note.processing.pending) ...[
                    ProcessingDot(label: l.rdProc),
                    RdText(l.rdProc, size: 13, color: context.rd.muted),
                  ],
                  if (note.processing == ProcessingState.failed)
                    RdText(processingText(context, note.processing), size: 13, color: context.rd.red),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: RdText(optimistic ?? note.content, size: 17, selectable: true),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final tag in r.tags.forNote(note.id)) RdChip(tag.label),
                  RdChip(
                    '',
                    key: const ValueKey('note-add-tag'),
                    icon: 'plus',
                    semanticsLabel: l.rdTag,
                    onPressed: () => _tags(r, note),
                  ),
                  RdChip(
                    l.rdAudio,
                    key: const ValueKey('note-add-audio'),
                    icon: 'mic',
                    onPressed: () => _addAudio(r, note),
                  ),
                ],
              ),
            ),
            if (r.voice.forNote(note.id).isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: RdText(l.rdAudioRecordings, size: 12.5, weight: FontWeight.w600, color: context.rd.muted),
              ),
              for (final clip in r.voice.forNote(note.id))
                ProductVoiceClipCard(
                  key: ValueKey('note-clip-${clip.id}'),
                  path: clip.path,
                  name: clip.name,
                  durationMs: clip.durationMs,
                  transcribed: clip.transcribed,
                  transcribing: _transcribingClipId == clip.id,
                  progressLabel: _transcribingClipId == clip.id && _clipChunkTotal > 0
                      ? '$_clipChunkDone / $_clipChunkTotal'
                      : null,
                  onTranscribe: _transcribingClipId == null ? () => unawaited(_transcribeNoteClip(r, note, clip)) : null,
                  onDelete: () => unawaited(r.voice.remove(clip.id)),
                ),
            ],
            if (r.tags.failure != null) ProductFailureView(r.tags.failure!),
            if (note.proposal != null && note.processing == ProcessingState.completed && optimistic == null)
              _proposal(context, r, note),
            if (pending?.state == UndoNoteState.committing)
              RdText(l.rdPendingChange, size: 13, color: context.rd.muted),
            if (relatedNotes.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(2, 2, 2, 8),
                child: RdText(l.rdRel, size: 13, color: context.rd.muted),
              ),
              for (final related in relatedNotes) _RelatedCard(runtime: r, note: note, related: related),
            ],
          ],
        ],
      );
    },
  );
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.value,
    this.danger = false,
    this.enabled = true,
  });
  final String icon, label;
  final _NoteAction value;
  final bool danger, enabled;
  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: enabled ? () => Navigator.pop(context, value) : null,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          spacing: 12,
          children: [
            RdIcon(
              icon,
              color: !enabled
                  ? context.rd.muted
                  : danger
                  ? context.rd.red
                  : context.rd.text,
            ),
            Expanded(
              child: RdText(
                label,
                color: !enabled
                    ? context.rd.muted
                    : danger
                    ? context.rd.red
                    : context.rd.text,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _RelatedCard extends StatelessWidget {
  const _RelatedCard({required this.runtime, required this.note, required this.related});
  final ProductRuntime runtime;
  final KnowledgeNote note;
  final NoteSourceReference related;
  @override
  Widget build(BuildContext context) {
    final ids = runtime.tags.forNote(note.id).map((t) => t.id).toSet();
    final shared = runtime.tags.forNote(related.noteId).where((t) => ids.contains(t.id)).firstOrNull;
    final known = runtime.workspace.notes.where((n) => n.id == related.noteId).firstOrNull;
    return RdCard(
      onTap: () => context.push('/note/${related.noteId}'),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RdText(rdNoteTitle(context, related.title, known?.content ?? ''), weight: FontWeight.w600),
                if (shared != null)
                  RdText('${context.l10n.rdShared}${rdIsolate(shared.label)}', size: 13, color: context.rd.muted),
              ],
            ),
          ),
          const RdIcon('chev', flip: true),
        ],
      ),
    );
  }
}

class _NoteEditForm extends StatefulWidget {
  const _NoteEditForm({required this.runtime, required this.note});
  final ProductRuntime runtime;
  final KnowledgeNote note;
  @override
  State<_NoteEditForm> createState() => _NoteEditFormState();
}

class _NoteEditFormState extends State<_NoteEditForm> {
  late String _title = widget.note.title ?? '', _content = widget.note.content;
  late final _body = TextEditingController(text: _content);
  late final int _scope;

  @override
  void initState() {
    super.initState();
    _scope = widget.runtime.workspace.scope;
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.runtime.workspace,
    builder: (context, _) {
      final l = context.l10n, w = widget.runtime.workspace, id = widget.note.id;
      final failure = w.detailFailureFor(id);
      final available =
          MediaQuery.sizeOf(context).height -
          MediaQuery.viewInsetsOf(context).bottom -
          MediaQuery.paddingOf(context).vertical;
      final compact = available < 260;
      return SizedBox(
        height: math.max(100, math.min(560, available - 38)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!compact)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: RdText(l.productEditNote, size: 18, weight: FontWeight.w600),
              ),
            Expanded(
              key: const ValueKey('note-edit-viewport'),
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  RedesignAuthField(
                    key: const ValueKey('edit-title'),
                    value: _title,
                    label: l.rdTph,
                    enabled: !w.busy,
                    onChanged: (v) => setState(() => _title = v),
                  ),
                  const SizedBox(height: 12),
                  KeyedSubtree(
                    key: const ValueKey('edit-content'),
                    child: SmartInput(
                      controller: _body,
                      enabled: !w.busy,
                      onChanged: (v) => setState(() => _content = v),
                      minLines: 5,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      style: RdTokens.style(context, size: 17),
                      decoration: InputDecoration(
                        hintText: l.rdCph,
                        hintStyle: RdTokens.style(context, size: 17, color: context.rd.muted),
                        filled: true,
                        fillColor: context.rd.bg,
                        contentPadding: const EdgeInsets.all(12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: context.rd.line),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: context.rd.line),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: context.rd.blue),
                        ),
                      ),
                    ),
                  ),
                  if (failure != null) ProductFailureView(failure),
                ],
              ),
            ),
            const SizedBox(height: 12),
            RdButton(
              l.productSaveEdit,
              key: const ValueKey('save-note-edit'),
              loading: w.busy,
              onPressed: _content.trim().isEmpty || w.coolingDown
                  ? null
                  : () async {
                      if (w.scope != _scope || w.detailFor(id) == null) return;
                      final ok = await w.edit(
                        NotePatch(
                          content: _content.trim(),
                          title: _title.trim().isEmpty ? null : _title.trim(),
                          includesTitle: true,
                        ),
                        noteId: id,
                      );
                      if (ok && context.mounted) Navigator.pop(context);
                    },
            ),
          ],
        ),
      );
    },
  );
}

class _NoteRecordSheet extends StatefulWidget {
  const _NoteRecordSheet({
    required this.permission,
    required this.attachments,
    required this.createRecorder,
    required this.onSaved,
  });
  final Future<PermissionStatus> Function() permission;
  final AttachmentStore attachments;
  final AudioRecorder Function() createRecorder;
  final Future<void> Function(String path, int durationMs) onSaved;

  @override
  State<_NoteRecordSheet> createState() => _NoteRecordSheetState();
}

class _NoteRecordSheetState extends State<_NoteRecordSheet> {
  AudioRecorder? _recorder;
  Timer? _tick;
  DateTime? _startedAt;
  bool _recording = false;
  bool _saving = false;
  String? _path;
  String? _error;
  Duration _elapsed = Duration.zero;

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final status = await widget.permission();
      if (!status.isGranted) {
        if (mounted) setState(() => _error = 'Microphone permission is required.');
        return;
      }
      final path = await widget.attachments.newRecordingPath();
      final recorder = widget.createRecorder();
      await recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1, bitRate: 64000), path: path);
      if (!mounted) {
        await recorder.cancel();
        await recorder.dispose();
        await AttachmentStore.deleteQuietly([path]);
        return;
      }
      _recorder = recorder;
      _path = path;
      _startedAt = DateTime.now();
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (mounted && _startedAt != null) setState(() => _elapsed = DateTime.now().difference(_startedAt!));
      });
      setState(() {
        _recording = true;
        _elapsed = Duration.zero;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not start recording.');
    }
  }

  Future<void> _stopAndSave() async {
    final recorder = _recorder;
    if (recorder == null || _saving) return;
    _tick?.cancel();
    setState(() => _saving = true);
    try {
      final outPath = await recorder.stop() ?? _path;
      await recorder.dispose();
      _recorder = null;
      if (outPath != null && await File(outPath).exists() && await File(outPath).length() > 0) {
        await widget.onSaved(outPath, _elapsed.inMilliseconds);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save recording.';
        });
      }
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    final r = _recorder;
    _recorder = null;
    if (r != null) {
      unawaited(r.cancel().catchError((Object _) {}).whenComplete(() => r.dispose().catchError((Object _) {})));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rd, l = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(
          children: [
            Expanded(child: RdText(l.rdRecordVoiceMemo, size: 21, height: 1.25, weight: FontWeight.w600, serif: true)),
            RdIconButton('x', label: l.rdCancel, onPressed: () => Navigator.of(context).pop()),
          ],
        ),
        if (_error != null) RdText(_error!, size: 13, color: c.red),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 14),
          decoration: BoxDecoration(
            color: c.surface2,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _recording ? c.lime : c.line),
          ),
          child: Column(
            spacing: 8,
            children: [
              Icon(_recording ? Icons.graphic_eq_rounded : Icons.mic_none_rounded, size: 32, color: _recording ? c.lime : c.muted),
              RdText(Fmt.duration(_elapsed.inMilliseconds), size: 24, weight: FontWeight.w700),
            ],
          ),
        ),
        if (!_recording)
          RdButton(l.rdRecordClip, icon: 'mic', onPressed: _start)
        else
          RdButton(l.rdSaveClip, loading: _saving, onPressed: _stopAndSave),
      ],
    );
  }
}
