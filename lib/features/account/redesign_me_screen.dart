import '../../core/format.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/product_runtime.dart';
import '../../app/providers.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/redesign_segments.dart';
import '../../data/ids.dart';
import '../../data/product/models.dart';
import '../../data/product/repositories.dart';
import '../../l10n/localizations.dart';
import '../workspace/note_share.dart';
import '../workspace/product_widgets.dart';
import 'laptop_stt_settings_card.dart';
import 'profile_controller.dart';
import 'profile_name_sheet.dart';

Future<String?> _pickImportJsonFile() async {
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['json'],
  );
  if (picked.isEmpty) return null;
  final file = picked.first;
  if (file.path != null) return await File(file.path!).readAsString();
  return null;
}

/// Injectable JSON picker for restoring exported FIKRAH note backups.
final noteImportPickerProvider = Provider<Future<String?> Function()>((ref) => _pickImportJsonFile);

class ProductMeScreen extends ConsumerStatefulWidget {
  const ProductMeScreen({super.key, required this.runtime});
  final ProductRuntime runtime;
  @override
  ConsumerState<ProductMeScreen> createState() => _MeState();
}

class _MeState extends ConsumerState<ProductMeScreen> {
  String? _scope;
  bool _exporting = false, _importing = false, _preferencesBusy = false;
  ProductFailure? _failure;
  void _loadStats() {
    final w = widget.runtime.workspace;
    final scope = '${w.accountId}:${w.selectedProjectId}';
    if (!TickerMode.valuesOf(context).enabled ||
        w.accountId == null ||
        w.selectedProjectId == null ||
        scope == _scope) {
      return;
    }
    _scope = scope;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !TickerMode.valuesOf(context).enabled) {
        _scope = null;
        return;
      }
      unawaited(w.loadGraph());
    });
  }

  Future<void> _preference(Future<void> Function() action) async {
    if (_preferencesBusy) return;
    setState(() {
      _preferencesBusy = true;
      _failure = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _failure = const ProductFailure(FailureKind.unavailable));
    } finally {
      if (mounted) setState(() => _preferencesBusy = false);
    }
  }

  Future<void> _export() async {
    if (_exporting) return;
    final r = widget.runtime, w = widget.runtime.workspace;
    final account = w.accountId, project = w.selected;
    if (account == null || project == null) return;
    setState(() {
      _exporting = true;
      _failure = null;
    });
    try {
      final notes = await r.repository.notes(account, project.id);
      if (!mounted || account != w.accountId || project.id != w.selectedProjectId) return;
      final json = {
        'format': 'fikrah-notes-v1',
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'scope': 'selected_project',
        'project': {'id': project.id, 'name': project.name},
        'notes': [
          for (final n in notes.where((n) => !r.undo.hiddenIds.contains(n.id)))
            {
              'id': n.id,
              'title': n.title,
              'content': n.content,
              'created_at': n.createdAt.toIso8601String(),
              'updated_at': n.updatedAt.toIso8601String(),
              'processing_status': n.processing.name,
              'concepts': n.concepts,
              'is_favorite': n.isFavorite,
              'device_tags': [for (final tag in r.tags.forNote(n.id)) tag.label],
            },
        ],
      };
      await ref
          .read(noteSharingProvider)
          .share(
            Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(json))),
            filename: 'FIKRAH-notes-${DateTime.now().millisecondsSinceEpoch}.json',
            mime: 'application/json',
          );
    } catch (error) {
      if (mounted && account == w.accountId) setState(() => _failure = ProductFailure.from(error));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _importNotes() async {
    if (_importing) return;
    final r = widget.runtime, w = r.workspace, l = context.l10n;
    final account = w.accountId, project = w.selected;
    if (account == null || project == null) return;
    setState(() {
      _importing = true;
      _failure = null;
    });
    try {
      final raw = await ref.read(noteImportPickerProvider)();
      if (raw == null || !mounted || account != w.accountId || project.id != w.selectedProjectId) return;
      final dynamic decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: RdText(l.rdImportInvalid), behavior: SnackBarBehavior.floating));
        }
        return;
      }
      final dynamic rawList = decoded is List ? decoded : (decoded is Map ? decoded['notes'] : null);
      if (rawList is! List) {
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: RdText(l.rdImportInvalid), behavior: SnackBarBehavior.floating));
        }
        return;
      }
      final existingNotes = await r.repository.notes(account, project.id);
      final seen = <(String, String)>{
        for (final n in existingNotes) ((n.title ?? '').trim(), n.content.trim()),
      };
      var imported = 0;
      for (final item in rawList) {
        if (item is! Map) continue;
        final content = item['content'] is String ? (item['content'] as String).trim() : '';
        if (content.isEmpty) continue;
        final title = item['title'] is String && (item['title'] as String).trim().isNotEmpty
            ? (item['title'] as String).trim()
            : null;
        final sig = (title ?? '', content);
        if (seen.contains(sig)) continue;
        seen.add(sig);
        final saved = await r.repository.createNote(
          CreateAttempt(
            accountId: account,
            projectId: project.id,
            key: newId(),
            content: content,
            title: title,
          ),
        );
        if (item['is_favorite'] == true && r.repository is FavoriteNotesRepository) {
          try {
            await (r.repository as FavoriteNotesRepository).setFavorite(account, saved.id, true);
          } catch (_) {
            // Preserve the imported note even if favorite flag is rejected.
          }
        }
        final rawTags = item['device_tags'];
        if (rawTags is List) {
          final tagIds = <String>{};
          for (final rawLabel in rawTags.whereType<String>()) {
            final label = rawLabel.trim();
            if (label.isEmpty) continue;
            final existingTag = r.tags.tags.where((t) => t.label.toLowerCase() == label.toLowerCase()).firstOrNull;
            final tag = existingTag ?? await r.tags.create(label);
            if (tag != null) tagIds.add(tag.id);
          }
          if (tagIds.isNotEmpty) {
            await r.tags.assign(saved.id, tagIds);
          }
        }
        imported++;
      }
      await w.retryWorkspace();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: RdText(imported > 0 ? l.rdImportedCount(imported) : l.rdImportEmpty),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    } catch (error) {
      if (mounted && account == w.accountId) setState(() => _failure = ProductFailure.from(error));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.runtime.workspace, widget.runtime.profile, widget.runtime.undo, widget.runtime.voice]),
    builder: (context, _) {
      _loadStats();
      final r = widget.runtime, w = r.workspace, p = r.profile, l = context.l10n;
      final theme = ref.watch(appThemeProvider).value ?? AppTheme.system;
      final language = ref.watch(appLanguageProvider).value ?? AppLanguage.en;
      final notesList = w.notes.where((n) => !r.undo.hiddenIds.contains(n.id)).toList();
      final edgesList = w.graph.edges
          .where((e) => !r.undo.hiddenIds.contains(e.source) && !r.undo.hiddenIds.contains(e.target))
          .toList();
      final sharing = ref.watch(noteSharingProvider);
      final notesLabel = notesList.length == 1 ? l.rdStat1Single : l.rdStat1;
      final edgesLabel = edgesList.length == 1 ? l.rdStat2Single : l.rdStat2;
      return RdPage(
        title: l.rdMe,
        header: const _MeHeader(),
        children: [
          if (_failure != null) ProductFailureView(_failure!),
          if (p.failure != null)
            ProductFailureView(
              p.failure!,
              onRetry: () =>
                  p.bind(r.session.account?.id, r.session.account?.email ?? '', serverName: r.session.account?.name),
            ),
          if (w.failure != null) ProductFailureView(w.failure!, onRetry: w.retryWorkspace),
          if (w.graphFailure != null) ProductFailureView(w.graphFailure!, onRetry: w.loadGraph),
          _MeAccountCard(
            profile: p,
            email: r.session.account?.email ?? '',
            notesCountText: w.failure == null ? '${Fmt.number(l, notesList.length)} $notesLabel' : '— $notesLabel',
            edgesCountText: w.graphFailure == null ? '${Fmt.number(l, edgesList.length)} $edgesLabel' : '— $edgesLabel',
            audioCount: r.voice.totalCount,
            notesLoading: w.loading,
            edgesLoading: w.graphLoading,
            projectContext: w.projects.any((proj) => !proj.isGeneral)
                ? l.uxProjectContext(rdIsolate(w.selected?.name ?? ''))
                : null,
          ),
          _MePreferencesCard(
            language: language,
            theme: theme,
            busy: _preferencesBusy,
            exporting: _exporting,
            importing: _importing,
            canExport: sharing.available && w.selected != null,
            canImport: w.selected != null,
            showExport: sharing.available,
            projectCount: w.projects.length,
            onLanguageChanged: (v) => _preference(() => ref.read(settingsRepoProvider).setLanguage(v)),
            onThemeChanged: (v) => _preference(() => ref.read(settingsRepoProvider).setTheme(v)),
            onExport: _export,
            onImport: _importNotes,
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 4, 8),
            child: RdText(l.rdAccountSection, size: 11, weight: FontWeight.w700, letterSpacing: 1.0, color: context.rd.muted),
          ),
          RdCard(
            margin: 12,
            padding: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    const RdLogo(size: 30),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RdText(l.rdAboutFikrah, size: 14, weight: FontWeight.w600),
                          RdText(l.rdVersionLabel, size: 11.5, color: context.rd.muted),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(height: 6),
                RdButton(
                  l.rdOut,
                  danger: true,
                  onPressed: () async {
                    final account = r.session.account?.id;
                    if (await rdConfirm(context, title: l.rdOutq, message: l.rdOutb, confirm: l.rdOut, danger: true)) {
                      if (context.mounted && account == r.session.account?.id) {
                        await w.flushDraft();
                        await r.undo.flushNow();
                        await r.session.signOut();
                      }
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _MeHeader extends StatelessWidget {
  const _MeHeader();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.only(top: 14, bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: RdText(l.rdMe, size: 29, height: 1.2, weight: FontWeight.w500, serif: true, lines: 1),
            ),
          ),
          const RdLogo(size: 32),
        ],
      ),
    );
  }
}

class _MeAccountCard extends StatelessWidget {
  const _MeAccountCard({
    required this.profile,
    required this.email,
    required this.notesCountText,
    required this.edgesCountText,
    required this.audioCount,
    required this.notesLoading,
    required this.edgesLoading,
    this.projectContext,
  });
  final ProfileController profile;
  final String email, notesCountText, edgesCountText;
  final int audioCount;
  final bool notesLoading, edgesLoading;
  final String? projectContext;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n, c = context.rd;
    return RdCard(
      margin: 12,
      padding: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 12,
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.lime,
                ),
                child: RdText(
                  profile.initial,
                  size: 20,
                  color: c.onLime,
                  weight: FontWeight.w700,
                ),
              ),
              Expanded(
                child: Semantics(
                  button: true,
                  label: l.rdEditName,
                  child: InkWell(
                    onTap: profile.loading || profile.busy ? null : () => editProfileName(context, profile),
                    borderRadius: BorderRadius.circular(10),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        spacing: 8,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (profile.loading)
                                  const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                else
                                  RdText(profile.name ?? l.rdAddName, size: 17, height: 1.3, weight: FontWeight.w700),
                                RdText(email, size: 12.5, color: c.muted, direction: TextDirection.ltr, lines: 1),
                              ],
                            ),
                          ),
                          if (!profile.loading)
                            Container(
                              key: const ValueKey('me-edit-name-cue'),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: c.surface2,
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(color: c.line),
                              ),
                              child: RdText(l.rdEdit, size: 12, weight: FontWeight.w600, height: 1.2),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 2),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (notesLoading)
                const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
              else
                RdText(notesCountText, size: 12.5, weight: FontWeight.w600, color: c.muted),
              RdText('·', size: 12.5, color: c.muted),
              if (edgesLoading)
                const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
              else
                RdText(edgesCountText, size: 12.5, weight: FontWeight.w600, color: c.muted),
              if (audioCount > 0) ...[
                RdText('·', size: 12.5, color: c.muted),
                RdText('${Fmt.number(l, audioCount)} ${l.rdAudio}', size: 12, color: c.muted),
              ],
              if (projectContext != null) ...[
                RdText('·', size: 12.5, color: c.muted),
                RdText(projectContext!, size: 12, color: c.muted),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsIconBadge extends StatelessWidget {
  const _SettingsIconBadge({required this.iconData});
  final IconData iconData;

  @override
  Widget build(BuildContext context) {
    final c = context.rd;
    return Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.line),
      ),
      child: Icon(iconData, size: 18, color: c.text),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.busy = false,
    this.onPressed,
  });
  final Widget icon;
  final String title, subtitle;
  final Widget? trailing;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.rd;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: c.text,
        alignment: AlignmentDirectional.centerStart,
        minimumSize: const Size(44, 52),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      ),
      child: Row(
        spacing: 12,
        children: [
          busy
              ? const SizedBox.square(
                  dimension: 34,
                  child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                )
              : icon,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                RdText(title, size: 14.5, weight: FontWeight.w600, height: 1.25),
                RdText(subtitle, size: 11.5, color: c.muted, lines: 1),
              ],
            ),
          ),
          ?trailing,
          RdIcon('chev', size: 16, color: c.muted),
        ],
      ),
    );
  }
}

class _MePreferencesCard extends StatelessWidget {
  const _MePreferencesCard({
    required this.language,
    required this.theme,
    required this.busy,
    required this.exporting,
    required this.importing,
    required this.canExport,
    required this.canImport,
    required this.showExport,
    required this.projectCount,
    required this.onLanguageChanged,
    required this.onThemeChanged,
    required this.onExport,
    required this.onImport,
  });
  final AppLanguage language;
  final AppTheme theme;
  final bool busy, exporting, importing, canExport, canImport, showExport;
  final int projectCount;
  final ValueChanged<AppLanguage> onLanguageChanged;
  final ValueChanged<AppTheme> onThemeChanged;
  final VoidCallback onExport, onImport;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n, c = context.rd;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 4, 8),
          child: RdText(l.rdPreferencesSection, size: 11, weight: FontWeight.w700, letterSpacing: 1.0, color: c.muted),
        ),
        RdCard(
          margin: 12,
          padding: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Row(
                spacing: 12,
                children: [
                  const _SettingsIconBadge(iconData: Icons.language_rounded),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RdText(l.rdLang, size: 14.5, weight: FontWeight.w600, height: 1.25),
                        RdText(l.rdLangSub, size: 11.5, color: c.muted, lines: 1),
                      ],
                    ),
                  ),
                ],
              ),
              RdSegments<AppLanguage>(
                values: {
                  AppLanguage.system: l.languageSystem,
                  AppLanguage.ar: l.languageArabic,
                  AppLanguage.en: l.languageEnglish,
                },
                selected: language,
                onChanged: busy ? null : onLanguageChanged,
              ),
              const Divider(height: 8),
              Row(
                spacing: 12,
                children: [
                  const _SettingsIconBadge(iconData: Icons.contrast_rounded),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RdText(l.rdTheme, size: 14.5, weight: FontWeight.w600, height: 1.25),
                        RdText(l.rdThemeSub, size: 11.5, color: c.muted, lines: 1),
                      ],
                    ),
                  ),
                ],
              ),
              RdSegments<AppTheme>(
                values: {AppTheme.light: l.rdLight, AppTheme.dark: l.rdDark, AppTheme.system: l.rdSys},
                selected: theme,
                onChanged: busy ? null : onThemeChanged,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 4, 8),
          child: RdText(l.rdWorkspaceVoiceSection, size: 11, weight: FontWeight.w700, letterSpacing: 1.0, color: c.muted),
        ),
        RdCard(
          margin: 12,
          padding: 10,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SettingsRow(
                key: const ValueKey('me-manage-projects'),
                icon: const _SettingsIconBadge(iconData: Icons.folder_outlined),
                title: l.projectsTitle,
                subtitle: l.rdProjectsSub,
                trailing: RdChip('${Fmt.number(l, projectCount)} · ${l.rdManage}', small: true),
                onPressed: () => context.push('/settings/projects'),
              ),
              const Divider(height: 6),
              const LaptopSttSettingsRow(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 4, 8),
          child: RdText(l.rdDataBackupSection, size: 11, weight: FontWeight.w700, letterSpacing: 1.0, color: c.muted),
        ),
        RdCard(
          margin: 12,
          padding: 10,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showExport) ...[
                _SettingsRow(
                  key: const ValueKey('me-export-notes'),
                  icon: const _SettingsIconBadge(iconData: Icons.upload_file_rounded),
                  title: l.rdExp,
                  subtitle: l.rdExportSub,
                  busy: exporting,
                  onPressed: exporting || !canExport ? null : onExport,
                ),
                const Divider(height: 6),
              ],
              _SettingsRow(
                key: const ValueKey('me-import-notes'),
                icon: const _SettingsIconBadge(iconData: Icons.download_rounded),
                title: l.rdImportNotes,
                subtitle: l.rdImportSub,
                busy: importing,
                onPressed: importing || !canImport ? null : onImport,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
