import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../../app/composer_navigation.dart';
import '../../app/product_runtime.dart';
import '../../app/product_state_providers.dart';
import '../../app/providers.dart';
import '../../core/format.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_segments.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/smart_input.dart';
import '../../core/widgets/smart_text.dart';
import '../../data/product/models.dart';
import '../../data/product/product_preferences.dart';
import '../../data/product/stt/laptop_stt_client.dart';
import '../../l10n/localizations.dart';
import '../workspace/local_voice_controller.dart';
import '../workspace/product_widgets.dart';
import '../workspace/tag_picker.dart';
import '../workspace/voice_clip_card.dart';
import '../workspace/workspace_controller.dart' show NoteDraft;
import 'capture_controller.dart';
import 'laptop_live_dictation_controller.dart';
import 'laptop_live_inline_view.dart';

class ProductComposerScreen extends ConsumerStatefulWidget {
  const ProductComposerScreen({super.key});
  @override
  ConsumerState<ProductComposerScreen> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<ProductComposerScreen> {
  ProductRuntime? _runtime;
  Object? _usedClip;
  bool _transcribing = false;
  bool? _useLocalOverride;
  String _localMode = 'hybrid';
  String? _transcribingClipId;
  int _clipChunkDone = 0, _clipChunkTotal = 0;
  ({String title, bool titleVisible, String content, String snippet})? _undoBanner;
  final List<({String title, bool titleVisible, String content})> _history = [];
  Timer? _undoBannerTimer;
  LaptopLiveDictationController? _laptopStt;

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

  Future<void> _pickAndAttachAudio(ProductRuntime r) async {
    final projectId = r.workspace.selectedProjectId;
    if (projectId == null) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['m4a', 'mp3', 'wav', 'aac', 'ogg', 'flac', 'webm'],
    );
    if (picked.isEmpty || !mounted || !identical(_runtime, r)) return;
    final file = picked.first;
    if (file.path == null) return;
    await r.voice.attachToDraft(
      projectId: projectId,
      sourcePath: file.path!,
      name: file.name,
      mimeType: _inferAudioMime(file.name),
    );
  }

  Future<void> _keepRecordedClip(ProductRuntime r) async {
    final clip = r.capture.clip;
    final projectId = r.workspace.selectedProjectId;
    if (clip == null || projectId == null) return;
    final name = 'Voice memo ${TimeOfDay.now().format(context)}';
    await r.voice.attachToDraft(
      projectId: projectId,
      sourcePath: clip.path,
      name: name,
      mimeType: clip.mimeType,
      durationMs: clip.duration.inMilliseconds,
    );
    r.capture.clearAfterSave();
  }

  Future<void> _transcribeSavedClip(
    ProductRuntime r,
    LocalVoiceClip clip,
    LaptopSttSettings sttSettings,
    bool useLocal,
  ) async {
    if (_transcribingClipId != null) return;
    final accountId = r.workspace.accountId;
    if (!useLocal && accountId == null) return;
    setState(() {
      _transcribingClipId = clip.id;
      _clipChunkDone = 0;
      _clipChunkTotal = 0;
    });
    try {
      final recorded = RecordedClip(clip.path, clip.mimeType, Duration(milliseconds: clip.durationMs));
      final text = useLocal
          ? await ref.read(laptopSttClientProvider).transcribeFile(
              sttSettings.url,
              recorded,
              mode: _localMode,
              token: sttSettings.token,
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
      if (!mounted || !identical(_runtime, r)) return;
      final trimmed = text.trim();
      if (trimmed.isNotEmpty) {
        _appendTranscript(r, trimmed);
        await r.voice.markTranscribed(clip.id);
      }
    } catch (error) {
      if (!mounted) return;
      final message = error is FormatException
          ? error.message
          : (useLocal ? 'Audio transcription failed. Check laptop STT server & pairing token.' : context.l10n.rdErr);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: SmartText(message), behavior: SnackBarBehavior.floating));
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

  void _pushSnapshot(NoteDraft draft) {
    final snap = (title: draft.title, titleVisible: draft.titleVisible, content: draft.content);
    if (_history.isNotEmpty && _history.last == snap) return;
    _history.add(snap);
    if (_history.length > 15) _history.removeAt(0);
  }

  void _restoreLastSnapshot(ProductRuntime r) {
    if (_history.isEmpty) return;
    final snap = _history.removeLast();
    _dismissUndoBanner();
    r.workspace.updateDraft(
      title: snap.title,
      titleVisible: snap.titleVisible,
      content: snap.content,
    );
    unawaited(r.workspace.flushDraft());
    if (mounted) setState(() {});
  }

  Future<void> _clearDraft(ProductRuntime r) async {
    final l = context.l10n;
    final yes = await rdConfirm(
      context,
      title: l.rdClearDraft,
      message: l.rdClearDraftBody,
      confirm: l.rdClearAction,
      danger: true,
    );
    if (!yes || !mounted) return;
    final draft = r.workspace.draft;
    _pushSnapshot(draft);
    final prevTitle = draft.title;
    final prevVisible = draft.titleVisible;
    final prevContent = draft.content;
    r.workspace.updateDraft(title: '', titleVisible: false, content: '');
    unawaited(r.workspace.flushDraft());
    _undoBannerTimer?.cancel();
    if (mounted) {
      setState(() {
        _undoBanner = (
          title: prevTitle,
          titleVisible: prevVisible,
          content: prevContent,
          snippet: l.rdStartOver,
        );
      });
      _undoBannerTimer = Timer(const Duration(seconds: 6), _dismissUndoBanner);
    }
  }

  LaptopLiveDictationController _ensureLaptopStt() => _laptopStt ??= LaptopLiveDictationController(
    client: ref.read(laptopSttClientProvider),
    permission: ref.read(microphonePermissionProvider),
    createRecorder: ref.read(audioRecorderFactoryProvider),
  );

  void _dismissUndoBanner() {
    _undoBannerTimer?.cancel();
    _undoBannerTimer = null;
    if (mounted && _undoBanner != null) setState(() => _undoBanner = null);
  }

  void _appendTranscript(ProductRuntime r, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final draft = r.workspace.draft;
    _pushSnapshot(draft);
    final previous = draft.content;
    r.workspace.updateDraft(content: previous.trim().isEmpty ? trimmed : '$previous\n\n$trimmed');
    unawaited(r.workspace.flushDraft());
    _undoBannerTimer?.cancel();
    if (mounted) {
      setState(() {
        _undoBanner = (
          title: draft.title,
          titleVisible: draft.titleVisible,
          content: previous,
          snippet: trimmed.length > 42 ? '${trimmed.substring(0, 42)}…' : trimmed,
        );
      });
      _undoBannerTimer = Timer(const Duration(seconds: 6), _dismissUndoBanner);
    }
  }

  Future<void> _openEnginePicker(BuildContext context, bool currentLocal, LaptopSttSettings sttSettings) => rdSheet<void>(
    context,
    child: _SttEngineSheet(
      useLocal: currentLocal,
      localMode: _localMode,
      serverUrl: sttSettings.url,
      lanUrl: sttSettings.lanUrl,
      token: sttSettings.token,
      isLan: sttSettings.isLan,
      client: ref.read(laptopSttClientProvider),
      onSelectEngine: (nextLocal) => setState(() => _useLocalOverride = nextLocal),
      onSelectMode: (nextMode) => setState(() => _localMode = nextMode),
      onSwitchTransport: (lan) async {
        final current = ref.read(laptopSttSettingsProvider);
        final nextUrl = lan
            ? (current.lanUrl.isNotEmpty ? current.lanUrl : 'http://192.168.1.4:8765')
            : ProductPreferencesStore.defaultLaptopSttUrl;
        await ref.read(laptopSttSettingsProvider.notifier).saveUrl(
          nextUrl,
          lanUrl: lan ? nextUrl : current.lanUrl,
          token: current.token,
        );
        return nextUrl;
      },
    ),
  );
  void _consume(ProductRuntime r) {
    final c = r.capture, w = r.workspace;
    if (c.state != CaptureState.review ||
        c.clip == null ||
        identical(_usedClip, c.clip) ||
        w.pendingAttempt != null ||
        !w.draftsReady ||
        w.busy) {
      return;
    }
    _usedClip = c.clip;
    final text = c.transcript.trim(), previous = w.draft.content;
    if (text.isNotEmpty) {
      _pushSnapshot(w.draft);
      w.updateDraft(content: previous.trim().isEmpty ? text : '$previous\n\n$text');
      unawaited(w.flushDraft());
    }
  }

  Future<void> _transcribe(ProductRuntime r) async {
    if (_transcribing) return;
    setState(() => _transcribing = true);
    final scope = r.workspace.scope;
    try {
      if (r.capture.state == CaptureState.recording) await r.capture.stop();
      if (!mounted || scope != r.workspace.scope || !identical(_runtime, r)) return;
      await r.capture.transcribe();
      if (mounted && scope == r.workspace.scope && identical(_runtime, r)) _consume(r);
    } finally {
      if (mounted) setState(() => _transcribing = false);
    }
  }

  void _preserveActiveLiveText(ProductRuntime r) {
    final stt = _laptopStt;
    if (stt == null) return;
    final leftover = stt.fullPreviewText;
    if (leftover.isNotEmpty && (stt.active || stt.phase == LaptopDictationPhase.error)) {
      _appendTranscript(r, leftover);
    }
    if (stt.active) unawaited(stt.cancel());
  }

  Future<void> _close(ProductRuntime r) async {
    final scope = r.workspace.scope;
    _dismissUndoBanner();
    _preserveActiveLiveText(r);
    unawaited(r.workspace.flushDraft());
    await r.capture.close();
    if (mounted && scope == r.workspace.scope && identical(_runtime, r)) ComposerNavigation.closeOf(context);
  }

  @override
  void dispose() {
    _undoBannerTimer?.cancel();
    _laptopStt?.dispose();
    final r = _runtime;
    if (r != null) {
      unawaited(r.workspace.flushDraft());
      unawaited(r.capture.close());
    }
    super.dispose();
  }

  Future<void> _pickTags(ProductRuntime r) async {
    final w = r.workspace;
    final scope = w.scope;
    final selected = await pickNoteTags(context, r.tags, w.draft.tagIds);
    if (mounted && selected != null && scope == w.scope && identical(_runtime, r)) {
      w.updateDraft(tagIds: selected);
    }
  }

  Future<void> _saveNote(ProductRuntime r) async {
    final w = r.workspace, c = r.capture, l = context.l10n;
    final scope = w.scope;
    final projectId = w.selectedProjectId;
    if (projectId != null && c.state == CaptureState.recorded && c.clip != null) {
      final clip = c.clip!;
      await r.voice.attachToDraft(
        projectId: projectId,
        sourcePath: clip.path,
        name: 'Voice memo ${TimeOfDay.now().format(context)}',
        mimeType: clip.mimeType,
        durationMs: clip.duration.inMilliseconds,
      );
      c.clearAfterSave();
    }
    if (projectId != null) {
      final draftClips = r.voice.forDraft(projectId);
      if (w.draft.content.trim().isEmpty && draftClips.isNotEmpty) {
        w.updateDraft(
          title: w.draft.title.trim().isEmpty ? draftClips.first.name : null,
          content: l.rdVoiceNotePlaceholder,
        );
      }
    }
    final saved = await w.save();
    if (saved == null || !mounted || scope != w.scope || !identical(_runtime, r)) return;
    if (projectId != null) {
      await r.voice.bindDraftToNote(projectId, saved.id);
    }
    _history.clear();
    _dismissUndoBanner();
    c.clearAfterSave();
    if (mounted) {
      final messenger = ScaffoldMessenger.of(context);
      context.go('/notes');
      messenger.showSnackBar(SnackBar(content: SmartText(l.rdSaved), behavior: SnackBarBehavior.floating));
    }
  }

  @override
  Widget build(BuildContext context) => ProductView(
    listenTo: (r) => [r.workspace, r.capture, r.tags, r.voice],
    builder: (context, r) {
      _runtime = r;
      final w = r.workspace, c = r.capture, l = context.l10n;
      final locked = w.busy || w.pendingAttempt != null || !w.draftsReady;
      if (c.state == CaptureState.review && !identical(_usedClip, c.clip)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(_runtime, r)) _consume(r);
        });
      }
      final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
      final available =
          MediaQuery.sizeOf(context).height -
          MediaQuery.viewInsetsOf(context).bottom -
          MediaQuery.paddingOf(context).vertical;
      final compact = keyboard && available < 260;
      final attemptProject = w.pendingAttempt?.projectId;
      final wrongProject = attemptProject != null && attemptProject != w.selectedProjectId;
      final problem = w.failure ?? w.attemptFailure;

      final sttSettings = ref.watch(laptopSttSettingsProvider);
      final useLocal = _useLocalOverride ?? sttSettings.enabled;
      final laptopStt = useLocal ? _ensureLaptopStt() : _laptopStt;
      VoidCallback? onStartVoice;
      if (useLocal && laptopStt != null) {
        onStartVoice = () => unawaited(
          laptopStt.startLive(
            sttSettings.url,
            mode: _localMode,
            token: sttSettings.token,
            onFinal: (text) => _appendTranscript(r, text),
          ),
        );
      }
      final draftClips = r.voice.forDraft(w.selectedProjectId);
      final hasDraftAudio = draftClips.isNotEmpty || c.state == CaptureState.recorded;

      return PopScope(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            _undoBannerTimer?.cancel();
            _preserveActiveLiveText(r);
            unawaited(w.flushDraft());
            unawaited(c.close());
          }
        },
        child: Scaffold(
          backgroundColor: context.rd.bg,
          body: SafeArea(
            child: Column(
              children: [
                if (!compact)
                  _ComposerTopBar(
                    runtime: r,
                    locked: locked,
                    useLocal: useLocal,
                    localMode: _localMode,
                    isLan: sttSettings.isLan,
                    canUndo: _history.isNotEmpty,
                    onUndo: () => _restoreLastSnapshot(r),
                    onClear: () => unawaited(_clearDraft(r)),
                    onClose: () => _close(r),
                    onPickEngine: () => _openEnginePicker(context, useLocal, sttSettings),
                  ),
                Expanded(
                  key: const ValueKey('capture-editor-viewport'),
                  child: _ComposerBody(
                    runtime: r,
                    locked: locked,
                    wrongProject: wrongProject,
                    attemptProject: attemptProject,
                    problem: problem,
                    onTranscribe: () {
                      if (useLocal && r.capture.clip != null) {
                        unawaited(() async {
                          final clip = r.capture.clip!;
                          final projectId = r.workspace.selectedProjectId;
                          if (projectId == null) return;
                          final saved = await r.voice.attachToDraft(
                            projectId: projectId,
                            sourcePath: clip.path,
                            name: 'Voice memo ${TimeOfDay.now().format(context)}',
                            mimeType: clip.mimeType,
                            durationMs: clip.duration.inMilliseconds,
                          );
                          r.capture.clearAfterSave();
                          if (saved != null && mounted) {
                            await _transcribeSavedClip(r, saved, sttSettings, true);
                          }
                        }());
                      } else {
                        unawaited(_transcribe(r));
                      }
                    },
                    onKeepRecorded: () => unawaited(_keepRecordedClip(r)),
                    onTranscribeSavedClip: (clip) => unawaited(_transcribeSavedClip(r, clip, sttSettings, useLocal)),
                    draftClips: draftClips,
                    transcribingClipId: _transcribingClipId,
                    clipChunkDone: _clipChunkDone,
                    clipChunkTotal: _clipChunkTotal,
                    laptopStt: useLocal ? laptopStt : null,
                    onKeepUnsaved: useLocal && laptopStt != null
                        ? () {
                            final saved = laptopStt.takeUnsavedText();
                            if (saved.isNotEmpty) _appendTranscript(r, saved);
                          }
                        : null,
                  ),
                ),
                if (_undoBanner != null && !compact)
                  _TranscriptUndoBanner(
                    snippet: _undoBanner!.snippet,
                    onUndo: () {
                      final banner = _undoBanner;
                      _dismissUndoBanner();
                      if (banner != null) {
                        if (_history.isNotEmpty) _history.removeLast();
                        r.workspace.updateDraft(
                          title: banner.title,
                          titleVisible: banner.titleVisible,
                          content: banner.content,
                        );
                        unawaited(r.workspace.flushDraft());
                        if (mounted) setState(() {});
                      }
                    },
                    onDismiss: _dismissUndoBanner,
                  ),
                if (!keyboard)
                  _ComposerToolStrip(
                    runtime: r,
                    locked: locked,
                    onPickTags: () => _pickTags(r),
                    onStartLaptopVoice: onStartVoice,
                    onPickAudioFile: () => unawaited(_pickAndAttachAudio(r)),
                    laptopSttActive: useLocal && (laptopStt?.active ?? false),
                  ),
                _ComposerSaveBar(
                  runtime: r,
                  locked: locked,
                  keyboard: keyboard,
                  compact: compact,
                  wrongProject: wrongProject,
                  hasDraftAudio: hasDraftAudio,
                  onClose: () => _close(r),
                  onPickTags: () => _pickTags(r),
                  onSave: () => _saveNote(r),
                  onStartMic: onStartVoice ?? c.start,
                  saveLabel: w.pendingAttempt == null
                      ? l.rdSave
                      : keyboard
                      ? l.actionStripRetry
                      : l.productReconcileTheSameSaveAttempt,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _ComposerTopBar extends StatelessWidget {
  const _ComposerTopBar({
    required this.runtime,
    required this.locked,
    required this.useLocal,
    required this.localMode,
    required this.isLan,
    required this.canUndo,
    required this.onUndo,
    required this.onClear,
    required this.onClose,
    required this.onPickEngine,
  });
  final ProductRuntime runtime;
  final bool locked, useLocal, isLan, canUndo;
  final String localMode;
  final VoidCallback onUndo, onClear, onClose, onPickEngine;

  @override
  Widget build(BuildContext context) {
    final w = runtime.workspace, l = context.l10n;
    final transport = isLan ? 'Wi-Fi' : 'USB';
    final engineLabel = useLocal
        ? switch (localMode) {
            'nano' => '$transport · Nano ▾',
            '2b' => '$transport · 2B ▾',
            _ => '$transport ▾',
          }
        : 'Cloud ▾';
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 10),
      child: Row(
        children: [
          RdIconButton('x', key: const ValueKey('composer-close'), label: l.rdCancel, onPressed: onClose),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: !canUndo
                ? const SizedBox.shrink(key: ValueKey('composer-undo-empty'))
                : Padding(
                    key: const ValueKey('composer-undo'),
                    padding: const EdgeInsetsDirectional.only(start: 4),
                    child: IconButton(
                      tooltip: l.rdUndo,
                      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                      padding: EdgeInsets.zero,
                      onPressed: locked ? null : onUndo,
                      icon: Icon(Icons.undo_rounded, size: 20, color: context.rd.lime),
                    ),
                  ),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: w.draftHasContentListenable,
            builder: (context, hasContent, _) => ValueListenableBuilder<int>(
              valueListenable: w.draftListenable,
              builder: (context, _, _) {
                final hasAny = hasContent || w.draft.title.trim().isNotEmpty;
                return AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 160),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: !hasAny
                      ? const SizedBox.shrink(key: ValueKey('composer-clear-empty'))
                      : Padding(
                          key: const ValueKey('composer-clear'),
                          padding: const EdgeInsetsDirectional.only(start: 4),
                          child: IconButton(
                            tooltip: l.rdStartOver,
                            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                            padding: EdgeInsets.zero,
                            onPressed: locked ? null : onClear,
                            icon: Icon(Icons.restart_alt_rounded, size: 20, color: context.rd.muted),
                          ),
                        ),
                );
              },
            ),
          ),
          const Spacer(),
          RdChip(
            engineLabel,
            key: const ValueKey('composer-stt-engine'),
            small: true,
            selected: useLocal,
            onPressed: locked ? null : onPickEngine,
          ),
          ValueListenableBuilder<int>(
            valueListenable: w.draftListenable,
            builder: (context, _, _) => w.draft.titleVisible
                ? const SizedBox.shrink()
                : Semantics(
                    button: true,
                    child: InkWell(
                      onTap: locked ? null : () => w.updateDraft(titleVisible: true),
                      borderRadius: BorderRadius.circular(99),
                      child: SizedBox(height: 44, child: Center(child: RdChip(l.rdAddt))),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ComposerBody extends StatelessWidget {
  const _ComposerBody({
    required this.runtime,
    required this.locked,
    required this.wrongProject,
    required this.attemptProject,
    required this.problem,
    required this.onTranscribe,
    required this.onKeepRecorded,
    required this.onTranscribeSavedClip,
    required this.draftClips,
    this.transcribingClipId,
    this.clipChunkDone = 0,
    this.clipChunkTotal = 0,
    this.laptopStt,
    this.onKeepUnsaved,
  });
  final ProductRuntime runtime;
  final bool locked, wrongProject;
  final String? attemptProject, transcribingClipId;
  final int clipChunkDone, clipChunkTotal;
  final ProductFailure? problem;
  final VoidCallback onTranscribe, onKeepRecorded;
  final ValueChanged<LocalVoiceClip> onTranscribeSavedClip;
  final List<LocalVoiceClip> draftClips;
  final LaptopLiveDictationController? laptopStt;
  final VoidCallback? onKeepUnsaved;

  @override
  Widget build(BuildContext context) {
    final w = runtime.workspace, c = runtime.capture, l = context.l10n;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (w.loading && w.selected == null) const Center(child: CircularProgressIndicator()),
        if (problem != null) ProductFailureView(problem!, onRetry: w.retryWorkspace),
        if (w.draftFailure) ...[
          RdText(l.rdDraftFailed, size: 13, color: context.rd.red),
          RdButton(l.actionStripRetry, primary: false, onPressed: w.draftsReady ? w.flushDraft : w.restoreDrafts),
        ],
        if (w.pendingAttempt != null) ...[
          RdText(l.productASaveAttemptIsUnresolvedRetryItsOriginal, size: 13, color: context.rd.muted),
          if (wrongProject && attemptProject != null && w.projects.any((project) => project.id == attemptProject))
            TextButton(
              onPressed: () => w.selectProject(attemptProject!),
              child: SmartText(l.productReturnToThePendingAttemptSProject),
            ),
        ],
        if (w.canReviewFailedAttempt)
          TextButton(
            onPressed: () async {
              final scope = w.scope, attempt = w.pendingAttempt;
              final yes = await rdConfirm(
                context,
                title: l.productReviewFailedSave,
                message: l.productNewIntentionalSaveExplanation,
                confirm: l.productReviewFailedSave,
              );
              if (yes && context.mounted && scope == w.scope && identical(attempt, w.pendingAttempt)) {
                await w.reviewFailedAttempt();
              }
            },
            child: SmartText(l.productReviewFailedSave),
          ),
        ValueListenableBuilder<int>(
          valueListenable: w.draftListenable,
          builder: (context, _, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (w.draft.titleVisible)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _DraftField(
                    key: ValueKey('capture-title-${w.selectedProjectId}'),
                    value: w.draft.title,
                    hint: l.rdTph,
                    title: true,
                    enabled: !locked,
                    onChanged: (v) => w.updateDraft(title: v, fromInput: true),
                  ),
                ),
              _DraftField(
                key: ValueKey('capture-content-${w.selectedProjectId}'),
                value: w.draft.content,
                hint: l.rdCph,
                enabled: !locked,
                onChanged: (v) => w.updateDraft(content: v, fromInput: true),
              ),
            ],
          ),
        ),
        if (laptopStt != null)
          ListenableBuilder(
            listenable: laptopStt!,
            builder: (context, _) => LaptopLiveInlineView(
              controller: laptopStt!,
              onStop: () => unawaited(laptopStt!.stopAndRefine()),
              onCancel: () => unawaited(laptopStt!.cancel()),
              onKeepUnsaved: onKeepUnsaved,
            ),
          ),
        if (c.failure != null) ProductFailureView(c.failure!, onOpenSettings: openAppSettings),
        if (c.state == CaptureState.recording)
          _ComposerRecordingCard(capture: c, onStop: () => unawaited(c.stop())),
        if (c.active && c.state != CaptureState.recording)
          const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (c.state == CaptureState.recorded && c.clip != null) ...[
          ProductVoiceClipCard(
            path: c.clip!.path,
            name: l.rdRecordClip,
            durationMs: c.clip!.duration.inMilliseconds,
            onDelete: () => unawaited(c.close()),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: RdButton(
                    l.rdSaveClip,
                    key: const ValueKey('keep-recorded-voice'),
                    primary: false,
                    onPressed: locked ? null : onKeepRecorded,
                  ),
                ),
                Expanded(
                  child: RdButton(
                    l.apiTranscribe,
                    key: const ValueKey('transcribe-product-voice'),
                    onPressed: c.coolingDown || locked ? null : onTranscribe,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (draftClips.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: RdText(l.rdAudioRecordings, size: 12, weight: FontWeight.w600, color: context.rd.muted),
          ),
          for (final clip in draftClips)
            ProductVoiceClipCard(
              key: ValueKey('draft-clip-${clip.id}'),
              path: clip.path,
              name: clip.name,
              durationMs: clip.durationMs,
              transcribed: clip.transcribed,
              transcribing: transcribingClipId == clip.id,
              progressLabel: transcribingClipId == clip.id && clipChunkTotal > 0
                  ? '$clipChunkDone / $clipChunkTotal'
                  : null,
              onTranscribe: transcribingClipId == null && !locked ? () => onTranscribeSavedClip(clip) : null,
              onDelete: () => unawaited(runtime.voice.remove(clip.id)),
            ),
        ],
        ValueListenableBuilder<int>(
          valueListenable: w.draftListenable,
          builder: (context, _, _) {
            final selectedTags = [for (final tag in runtime.tags.tags) if (w.draft.tagIds.contains(tag.id)) tag];
            if (selectedTags.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final tag in selectedTags) RdChip(tag.label, small: true)],
              ),
            );
          },
        ),
        for (final pdf in c.localPdfs)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: RdText(pdf.name, size: 13),
            subtitle: RdText(l.rdOnDevice, size: 12, color: context.rd.muted),
            trailing: const RdIcon('file'),
            onTap: () => c.openPdf(pdf),
          ),
      ],
    );
  }
}

class _ComposerRecordingCard extends StatelessWidget {
  const _ComposerRecordingCard({required this.capture, required this.onStop});
  final CaptureController capture;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RdCard(
          ai: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final status = Row(
                children: [
                  const _VoiceWave(),
                  const SizedBox(width: 8),
                  Expanded(child: RdText(l.rdLis, color: context.rd.purple)),
                ],
              );
              final stop = RdButton(l.rdStop, full: false, onPressed: onStop);
              return constraints.maxWidth < 420
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [status, stop])
                  : Row(spacing: 8, children: [Expanded(child: status), stop]);
            },
          ),
        ),
        RepaintBoundary(
          child: ValueListenableBuilder<Duration>(
            valueListenable: capture.elapsedListenable,
            builder: (context, elapsed, _) => RdText(
              '${Fmt.duration(elapsed.inMilliseconds)} / 1:00',
              key: const ValueKey('recording-time'),
              size: 12,
              color: context.rd.muted,
            ),
          ),
        ),
      ],
    );
  }
}

class _ComposerToolStrip extends StatelessWidget {
  const _ComposerToolStrip({
    required this.runtime,
    required this.locked,
    required this.onPickTags,
    this.onStartLaptopVoice,
    this.onPickAudioFile,
    this.laptopSttActive = false,
  });
  final ProductRuntime runtime;
  final bool locked;
  final VoidCallback onPickTags;
  final VoidCallback? onStartLaptopVoice;
  final VoidCallback? onPickAudioFile;
  final bool laptopSttActive;

  @override
  Widget build(BuildContext context) {
    final w = runtime.workspace, c = runtime.capture, l = context.l10n;
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: context.rd.line))),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 9, 16, 8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tools = <Widget>[
              _CaptureTool(
                onStartLaptopVoice != null ? 'Live' : l.rdVoice,
                icon: 'mic',
                key: const ValueKey('record-product-voice'),
                onPressed: locked || c.active || c.pickingPdf || laptopSttActive
                    ? null
                    : (onStartLaptopVoice ?? c.start),
              ),
              if (onStartLaptopVoice != null)
                _CaptureTool(
                  l.rdRecordClip,
                  icon: 'mic',
                  key: const ValueKey('record-saved-voice'),
                  onPressed: locked || c.active || c.pickingPdf || laptopSttActive ? null : c.start,
                ),
              if (onPickAudioFile != null)
                _CaptureTool(
                  l.rdAudio,
                  icon: 'wave',
                  key: const ValueKey('import-long-audio'),
                  onPressed: locked || c.active || laptopSttActive ? null : onPickAudioFile,
                ),
              _CaptureTool(l.rdPdf, icon: 'file', onPressed: c.pickingPdf || c.active ? null : c.pickPdf),
              _CaptureTool(l.rdTag, icon: 'tag', onPressed: locked || runtime.tags.loading ? null : onPickTags),
            ];
            final count = ValueListenableBuilder<int>(
              valueListenable: w.draftLengthListenable,
              builder: (context, length, _) => RdText(Fmt.number(l, length), size: 12, color: context.rd.muted),
            );
            return MediaQuery.textScalerOf(context).scale(13) > 18 || constraints.maxWidth < 288
                ? Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [...tools, count])
                : Row(
                    spacing: 5,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(spacing: 5, children: tools),
                        ),
                      ),
                      count,
                    ],
                  );
          },
        ),
      ),
    );
  }
}

class _ComposerSaveBar extends StatelessWidget {
  const _ComposerSaveBar({
    required this.runtime,
    required this.locked,
    required this.keyboard,
    required this.compact,
    required this.wrongProject,
    this.hasDraftAudio = false,
    required this.saveLabel,
    required this.onClose,
    required this.onPickTags,
    required this.onSave,
    required this.onStartMic,
  });
  final ProductRuntime runtime;
  final bool locked, keyboard, compact, wrongProject, hasDraftAudio;
  final String saveLabel;
  final VoidCallback onClose, onPickTags, onSave, onStartMic;

  @override
  Widget build(BuildContext context) {
    final w = runtime.workspace, c = runtime.capture, l = context.l10n;
    final save = ValueListenableBuilder<bool>(
      valueListenable: w.draftHasContentListenable,
      builder: (context, hasContent, _) => RdButton(
        saveLabel,
        key: const ValueKey('save-product-note'),
        loading: w.busy,
        onPressed:
            c.active ||
                w.selected == null ||
                !w.draftsReady ||
                w.coolingDown ||
                wrongProject ||
                (w.pendingAttempt == null && !hasContent && !hasDraftAudio)
            ? null
            : onSave,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(border: keyboard ? Border(top: BorderSide(color: context.rd.line)) : null),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(16, keyboard ? 8 : 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!keyboard)
              ValueListenableBuilder<bool>(
                valueListenable: w.draftHasContentListenable,
                builder: (context, hasContent, _) => hasContent || hasDraftAudio
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: RdText(l.rdSh, size: 13, color: context.rd.muted),
                      ),
              ),
            if (keyboard)
              Row(
                spacing: 4,
                children: [
                  if (compact)
                    RdIconButton('x', key: const ValueKey('composer-close'), label: l.rdCancel, onPressed: onClose),
                  RdIconButton('mic', label: l.rdVoice, onPressed: locked || c.active || c.pickingPdf ? null : onStartMic),
                  RdIconButton('file', label: l.rdPdf, onPressed: c.pickingPdf || c.active ? null : c.pickPdf),
                  RdIconButton('tag', label: l.rdTag, onPressed: locked || runtime.tags.loading ? null : onPickTags),
                  Expanded(child: save),
                ],
              )
            else
              save,
          ],
        ),
      ),
    );
  }
}

class _CaptureTool extends StatelessWidget {
  const _CaptureTool(this.label, {super.key, required this.icon, this.onPressed});
  final String label, icon;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: context.rd.text,
      disabledForegroundColor: context.rd.muted,
      backgroundColor: context.rd.surface2,
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(99),
        side: BorderSide(color: context.rd.line),
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [RdIcon(icon, size: 16), RdText(label, size: 12.5, lines: 1)],
    ),
  );
}

class _DraftField extends StatefulWidget {
  const _DraftField({
    super.key,
    required this.value,
    required this.hint,
    required this.enabled,
    required this.onChanged,
    this.title = false,
  });
  final String value, hint;
  final bool enabled, title;
  final ValueChanged<String> onChanged;
  @override
  State<_DraftField> createState() => _DraftFieldState();
}

class _DraftFieldState extends State<_DraftField> {
  late final _controller = TextEditingController(text: widget.value);
  @override
  void didUpdateWidget(_DraftField old) {
    super.didUpdateWidget(old);
    if (_controller.text != widget.value) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: widget.title ? 44 : 200),
    child: SmartInput(
      controller: _controller,
      enabled: widget.enabled,
      minLines: widget.title ? 1 : 6,
      keyboardType: widget.title ? TextInputType.text : TextInputType.multiline,
      textInputAction: widget.title ? TextInputAction.next : TextInputAction.newline,
      maxLines: null,
      onChanged: widget.onChanged,
      style: RdTokens.style(
        context,
        size: widget.title ? 26 : 16.5,
        height: widget.title ? 1.3 : 1.65,
        weight: widget.title ? FontWeight.w600 : FontWeight.w400,
        serif: widget.title,
      ),
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: RdTokens.style(
          context,
          size: widget.title ? 26 : 16.5,
          height: widget.title ? 1.3 : 1.65,
          weight: widget.title ? FontWeight.w600 : FontWeight.w400,
          serif: widget.title,
          color: context.rd.muted,
        ),
        filled: false,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 4),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
      ),
    ),
  );
}

class _VoiceWave extends StatefulWidget {
  const _VoiceWave();
  @override
  State<_VoiceWave> createState() => _VoiceWaveState();
}

class _VoiceWaveState extends State<_VoiceWave> with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.stop();
    } else {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ExcludeSemantics(
      child: SizedBox(
        height: 32,
        child: AnimatedBuilder(
        animation: _animation,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 3,
          children: List.generate(14, (i) {
            final elapsed = (_animation.lastElapsedDuration?.inMilliseconds ?? 0) - i * 70;
            final phase = (elapsed % 900) / 900;
            final triangular = phase <= .5 ? phase * 2 : (1 - phase) * 2;
            final scale = MediaQuery.disableAnimationsOf(context) || elapsed < 0
                ? 1.0
                : .2 + .8 * Curves.easeInOut.transform(triangular);
            return Transform.scale(
              scaleY: scale,
              child: Container(
                width: 4,
                height: 32,
                decoration: BoxDecoration(color: context.rd.purple, borderRadius: BorderRadius.circular(3)),
              ),
            );
          }),
        ),
      ),
    ),
  ),
  );
}

class _TranscriptUndoBanner extends StatelessWidget {
  const _TranscriptUndoBanner({
    required this.snippet,
    required this.onUndo,
    required this.onDismiss,
  });
  final String snippet;
  final VoidCallback onUndo;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = context.rd;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Material(
        key: const ValueKey('composer-transcript-banner'),
        color: c.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: c.line),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 4, 6),
          child: Row(
            spacing: 6,
            children: [
              Icon(Icons.check_circle_outline, size: 16, color: c.lime),
              Expanded(
                child: RdText(snippet, size: 12, color: c.text, lines: 1),
              ),
              TextButton(
                key: const ValueKey('composer-transcript-undo'),
                onPressed: onUndo,
                style: TextButton.styleFrom(
                  foregroundColor: c.lime,
                  minimumSize: const Size(44, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: RdText(context.l10n.rdUndo, size: 12, weight: FontWeight.w600, color: c.lime),
              ),
              IconButton(
                key: const ValueKey('composer-transcript-hide'),
                tooltip: context.l10n.rdDismiss,
                onPressed: onDismiss,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                icon: Icon(Icons.close, size: 16, color: c.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SttEngineSheet extends StatefulWidget {
  const _SttEngineSheet({
    required this.useLocal,
    required this.localMode,
    required this.serverUrl,
    required this.lanUrl,
    required this.token,
    required this.isLan,
    required this.client,
    required this.onSelectEngine,
    required this.onSelectMode,
    required this.onSwitchTransport,
  });
  final bool useLocal, isLan;
  final String localMode;
  final String serverUrl;
  final String lanUrl;
  final String token;
  final LaptopSttClient client;
  final ValueChanged<bool> onSelectEngine;
  final ValueChanged<String> onSelectMode;
  final Future<String> Function(bool lan) onSwitchTransport;

  @override
  State<_SttEngineSheet> createState() => _SttEngineSheetState();
}

class _SttEngineSheetState extends State<_SttEngineSheet> {
  late bool _useLocal = widget.useLocal;
  late String _mode = widget.localMode;
  late bool _isLan = widget.isLan;
  late String _serverUrl = widget.serverUrl;
  bool _checking = false;
  String? _status;
  bool _ok = false;

  Future<void> _switchTransport(bool lan) async {
    final nextUrl = await widget.onSwitchTransport(lan);
    if (!mounted) return;
    setState(() {
      _isLan = lan;
      _serverUrl = nextUrl;
      _status = null;
      _ok = false;
    });
  }

  Future<void> _checkServer() async {
    setState(() {
      _checking = true;
      _status = null;
    });
    try {
      final token = widget.token.trim();
      final res = await widget.client.health(_serverUrl, token: token);
      if (!mounted) return;
      final vram = res.vramFreeMb == null ? '' : ' · ${res.vramFreeMb} MiB free';
      final link = _isLan ? 'Wi-Fi' : 'USB';
      final badToken = res.tokenValid == false || (_isLan && res.authRequired && token.isEmpty);
      setState(() {
        _ok = res.ok && !badToken;
        _status = badToken
            ? '$link reachable, but pairing token is missing or wrong (Me → Local STT).'
            : res.ok
            ? '$link OK · Nano ${res.liveDevice.toUpperCase()} · 2B ${res.refineDevice.toUpperCase()}$vram'
            : 'Server online, check models';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _status = _isLan
            ? 'Wi-Fi LAN offline — run start.sh --lan & check token'
            : 'USB tunnel offline — run start.sh & adb reverse';
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rd;
    final hasToken = widget.token.trim().isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(
          children: [
            Expanded(
              child: RdText(
                context.l10n.sttEngineTitle,
                size: 21,
                height: 1.25,
                weight: FontWeight.w600,
                serif: true,
              ),
            ),
            RdIconButton('x', label: context.l10n.rdCancel, onPressed: () => Navigator.of(context).pop()),
          ],
        ),
        RdText(
          'Switch between Cloud API and your laptop GPU (${_isLan ? "Wi-Fi LAN" : "USB"}) right here. Configure URL/token in Me → Local STT.',
          size: 13,
          color: c.muted,
        ),
        RdSegments<bool>(
          values: const {false: 'Cloud API', true: 'Local (Laptop)'},
          selected: _useLocal,
          onChanged: (value) {
            setState(() => _useLocal = value);
            widget.onSelectEngine(value);
          },
        ),
        if (!_useLocal)
          RdText(
            context.l10n.sttCloudDesc,
            size: 12,
            color: c.muted,
          )
        else ...[
          RdSegments<bool>(
            values: const {false: 'USB (adb)', true: 'Wi-Fi LAN'},
            selected: _isLan,
            onChanged: (lan) => _switchTransport(lan),
          ),
          if (_isLan)
            RdText(
              hasToken
                  ? 'Pairing token configured · $_serverUrl'
                  : 'Pairing token missing — set it in Me → Local STT (Laptop).',
              size: 12,
              color: hasToken ? c.muted : c.red,
            ),
          RdText(context.l10n.sttLocalModelMode, size: 13, weight: FontWeight.w600),
          RdSegments<String>(
            values: const {'hybrid': 'Hybrid', 'nano': 'Nano fast', '2b': 'Cohere 2B'},
            selected: _mode,
            onChanged: (value) {
              setState(() => _mode = value);
              widget.onSelectMode(value);
            },
          ),
          RdText(
            switch (_mode) {
              'nano' => 'Cohere 2.0 Nano only (~30ms, fastest live preview).',
              '2b' => 'Cohere Arabic 2B only (max Arabic+EN accuracy on CUDA).',
              _ => 'Nano live captions + automatic Cohere 2B CUDA refinement.',
            },
            size: 12,
            color: c.muted,
          ),
          RdButton(
            _checking ? 'Checking...' : 'Check laptop server',
            primary: false,
            onPressed: _checking ? null : _checkServer,
          ),
          if (_status != null)
            RdText(_status!, size: 12, color: _ok ? c.green : c.red),
        ],
      ],
    );
  }
}
