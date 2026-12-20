import '../../core/format.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/product_runtime.dart';
import '../../app/providers.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/redesign_segments.dart';
import '../../data/product/models.dart';
import '../../l10n/localizations.dart';
import '../workspace/note_share.dart';
import '../workspace/product_widgets.dart';
import 'laptop_stt_settings_card.dart';
import 'profile_controller.dart';
import 'profile_name_sheet.dart';

class ProductMeScreen extends ConsumerStatefulWidget {
  const ProductMeScreen({super.key, required this.runtime});
  final ProductRuntime runtime;
  @override
  ConsumerState<ProductMeScreen> createState() => _MeState();
}

class _MeState extends ConsumerState<ProductMeScreen> {
  String? _scope;
  bool _exporting = false, _preferencesBusy = false;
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.runtime.workspace, widget.runtime.profile, widget.runtime.undo]),
    builder: (context, _) {
      _loadStats();
      final r = widget.runtime, w = r.workspace, p = r.profile, l = context.l10n;
      final theme = ref.watch(appThemeProvider).value ?? AppTheme.system;
      final language = ref.watch(appLanguageProvider).value ?? AppLanguage.en;
      final notes = w.notes.where((n) => !r.undo.hiddenIds.contains(n.id));
      final edges = w.graph.edges.where(
        (e) => !r.undo.hiddenIds.contains(e.source) && !r.undo.hiddenIds.contains(e.target),
      );
      final sharing = ref.watch(noteSharingProvider);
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
          _MeProfileRow(profile: p, email: r.session.account?.email ?? ''),
          if (w.projects.any((proj) => !proj.isGeneral))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: RdText(l.uxProjectContext(rdIsolate(w.selected?.name ?? '')), size: 13, color: context.rd.muted),
            ),
          if (w.failure != null) ProductFailureView(w.failure!, onRetry: w.retryWorkspace),
          if (w.graphFailure != null) ProductFailureView(w.graphFailure!, onRetry: w.loadGraph),
          _MeStatsGrid(
            notesValue: w.failure == null ? Fmt.number(l, notes.length) : '—',
            notesLoading: w.loading,
            edgesValue: w.graphFailure == null ? Fmt.number(l, edges.length) : '—',
            edgesLoading: w.graphLoading,
          ),
          _MePreferencesCard(
            language: language,
            theme: theme,
            busy: _preferencesBusy,
            exporting: _exporting,
            canExport: sharing.available && w.selected != null,
            showExport: sharing.available,
            onLanguageChanged: (v) => _preference(() => ref.read(settingsRepoProvider).setLanguage(v)),
            onThemeChanged: (v) => _preference(() => ref.read(settingsRepoProvider).setTheme(v)),
            onExport: _export,
          ),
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
      );
    },
  );
}

class _MeHeader extends StatelessWidget {
  const _MeHeader();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(0, 14, 44, 10),
            child: Row(
              spacing: 8,
              children: [
                const RdLogo(),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: RdText(l.rdMe, size: 22, weight: FontWeight.w600, lines: 1),
                  ),
                ),
              ],
            ),
          ),
          PositionedDirectional(
            top: 8,
            end: 0,
            child: IconButton(
              tooltip: l.uiSettings,
              onPressed: () => context.push('/settings'),
              icon: Icon(Icons.settings_outlined, size: 22, color: context.rd.text),
            ),
          ),
        ],
      ),
    );
  }
}

class _MeProfileRow extends StatelessWidget {
  const _MeProfileRow({required this.profile, required this.email});
  final ProfileController profile;
  final String email;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        spacing: 14,
        children: [
          Container(
            width: 68,
            height: 68,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.rd.purple,
              border: Border.all(color: context.rd.lime, width: 3),
            ),
            child: RdText(
              profile.initial,
              size: 28,
              color: context.rd.dark ? context.rd.bg : Colors.white,
              weight: FontWeight.w600,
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
                              const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                            else
                              RdText(profile.name ?? l.rdAddName, size: 19, weight: FontWeight.w700),
                            RdText(email, size: 13, color: context.rd.muted, direction: TextDirection.ltr),
                          ],
                        ),
                      ),
                      if (!profile.loading)
                        ExcludeSemantics(
                          child: RdIcon(
                            'chev',
                            key: const ValueKey('me-edit-name-cue'),
                            size: 18,
                            color: context.rd.muted,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MeStatsGrid extends StatelessWidget {
  const _MeStatsGrid({
    required this.notesValue,
    required this.notesLoading,
    required this.edgesValue,
    required this.edgesLoading,
  });
  final String notesValue, edgesValue;
  final bool notesLoading, edgesLoading;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final items = [
      (label: l.rdStat1, value: notesValue, loading: notesLoading),
      (label: l.rdStat2, value: edgesValue, loading: edgesLoading),
    ];
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final tileHeight = (66 * textScale + 36).clamp(96.0, 260.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: items.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          mainAxisExtent: tileHeight,
        ),
        itemBuilder: (context, index) {
          final item = items[index];
          return _Stat(item.label, value: item.value, loading: item.loading);
        },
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
    required this.canExport,
    required this.showExport,
    required this.onLanguageChanged,
    required this.onThemeChanged,
    required this.onExport,
  });
  final AppLanguage language;
  final AppTheme theme;
  final bool busy, exporting, canExport, showExport;
  final ValueChanged<AppLanguage> onLanguageChanged;
  final ValueChanged<AppTheme> onThemeChanged;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return RdCard(
      margin: 10,
      padding: 10,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RdText(l.rdPreferencesSection, size: 10.5, weight: FontWeight.w700, color: context.rd.muted),
          RdText(l.rdLang, weight: FontWeight.w600),
          RdSegments<AppLanguage>(
            values: {
              AppLanguage.system: l.languageSystem,
              AppLanguage.ar: l.languageArabic,
              AppLanguage.en: l.languageEnglish,
            },
            selected: language,
            onChanged: busy ? null : onLanguageChanged,
          ),
          const Divider(height: 10),
          RdText(l.rdTheme, weight: FontWeight.w600),
          RdSegments<AppTheme>(
            values: {AppTheme.light: l.rdLight, AppTheme.dark: l.rdDark, AppTheme.system: l.rdSys},
            selected: theme,
            onChanged: busy ? null : onThemeChanged,
          ),
          const Divider(height: 10),
          RdText(l.rdWorkspaceVoiceSection, size: 10.5, weight: FontWeight.w700, color: context.rd.muted),
          TextButton(
            key: const ValueKey('me-manage-projects'),
            onPressed: () => context.push('/settings/projects'),
            style: TextButton.styleFrom(
              foregroundColor: context.rd.text,
              alignment: AlignmentDirectional.centerStart,
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Row(
              spacing: 12,
              children: [
                const RdIcon('file', size: 20),
                Expanded(child: RdText(l.projectsTitle)),
                RdText(l.rdManage, size: 12, color: context.rd.muted),
                RdIcon('chev', size: 16, color: context.rd.muted),
              ],
            ),
          ),
          const LaptopSttSettingsRow(),
          if (showExport)
            TextButton(
              onPressed: exporting || !canExport ? null : onExport,
              style: TextButton.styleFrom(
                foregroundColor: context.rd.text,
                alignment: AlignmentDirectional.centerStart,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Row(
                spacing: 12,
                children: [
                  if (exporting)
                    const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    const RdIcon('share'),
                  Expanded(child: RdText(l.rdExp)),
                  RdIcon('chev', size: 16, color: context.rd.muted),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, {required this.value, required this.loading});
  final String label, value;
  final bool loading;
  @override
  Widget build(BuildContext context) => RdCard(
    margin: 0,
    child: Column(
      children: [
        if (loading)
          const SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2))
        else
          RdText(value, size: 22, weight: FontWeight.w700),
        RdText(label, size: 13, color: context.rd.muted),
      ],
    ),
  );
}
