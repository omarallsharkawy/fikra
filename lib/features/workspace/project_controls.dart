import '../../l10n/localizations.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/product_runtime.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/fikra_widgets.dart';
import '../../core/widgets/redesign_widgets.dart';
import 'product_widgets.dart';
import 'workspace_controller.dart';

/// Animated project switcher pill with rotating chevron and modal quick-switcher sheet.
class ProjectSwitcherPill extends StatefulWidget {
  const ProjectSwitcherPill({
    super.key,
    required this.workspace,
    this.maxWidth = 132,
    this.compact = false,
  });
  final WorkspaceController workspace;
  final double maxWidth;
  final bool compact;

  @override
  State<ProjectSwitcherPill> createState() => _ProjectSwitcherPillState();
}

class _ProjectSwitcherPillState extends State<ProjectSwitcherPill> {
  bool _open = false;
  bool _pressed = false;

  Future<void> _showSwitcher() async {
    final w = widget.workspace;
    if (w.selected == null || _open) return;
    setState(() => _open = true);
    try {
      await rdSheet<void>(
        context,
        child: _ProjectQuickSwitchSheet(workspace: w),
      );
    } finally {
      if (mounted) setState(() => _open = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.workspace;
    final selected = w.selected;
    if (selected == null) return const SizedBox.shrink();
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced ? Duration.zero : const Duration(milliseconds: 200);
    return Semantics(
      button: true,
      label: context.l10n.projectsTitle,
      child: AnimatedScale(
        scale: _pressed ? 0.95 : 1.0,
        duration: reduced ? Duration.zero : const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: Material(
          color: context.rd.surface,
          shape: StadiumBorder(
            side: BorderSide(
              color: _open ? (context.rd.dark ? context.rd.limeBright : context.rd.lime) : context.rd.line,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTapDown: (_) => setState(() => _pressed = true),
            onTapCancel: () => setState(() => _pressed = false),
            onTapUp: (_) => setState(() => _pressed = false),
            onTap: _showSwitcher,
            child: Container(
              constraints: BoxConstraints(minHeight: 38, maxWidth: widget.maxWidth),
              padding: EdgeInsets.symmetric(horizontal: widget.compact ? 11 : 13, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: widget.compact ? 3 : 4,
                children: [
                  Flexible(
                    child: RdText(
                      selected.name,
                      size: widget.compact ? 12.5 : 13,
                      weight: FontWeight.w500,
                      height: 1.2,
                      lines: 1,
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0.0,
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: widget.compact ? 15 : 16,
                      color: context.rd.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectQuickSwitchSheet extends StatelessWidget {
  const _ProjectQuickSwitchSheet({required this.workspace});
  final WorkspaceController workspace;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n, c = context.rd;
    final accent = c.dark ? c.limeBright : c.lime;
    return ListenableBuilder(
      listenable: workspace,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            children: [
              Expanded(
                child: RdText(l.projectsTitle, size: 22, height: 1.25, weight: FontWeight.w600, serif: true),
              ),
              RdIconButton('x', label: l.rdCancel, onPressed: () => Navigator.of(context).pop()),
            ],
          ),
          for (final project in workspace.projects)
            Builder(
              builder: (context) {
                final selected = project.id == workspace.selectedProjectId;
                return Material(
                  key: ValueKey('quick-project-${project.id}'),
                  color: selected ? accent.withValues(alpha: c.dark ? 0.14 : 0.10) : c.surface2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: selected ? accent.withValues(alpha: 0.7) : c.line, width: selected ? 1.4 : 1),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: workspace.busy || workspace.loading
                        ? null
                        : () {
                            workspace.selectProject(project.id);
                            Navigator.of(context).pop();
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        spacing: 12,
                        children: [
                          Icon(
                            selected ? Icons.check_circle_rounded : Icons.folder_outlined,
                            size: 20,
                            color: selected ? accent : c.muted,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                RdText(project.name, size: 15.5, weight: FontWeight.w600, serif: true),
                                if (project.isGeneral)
                                  RdText(l.rdDefaultSpace, size: 11.5, color: c.muted),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          const Divider(height: 6),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: RdButton(
                  l.productNewProject,
                  icon: 'plus',
                  onPressed: workspace.busy || workspace.loading
                      ? null
                      : () async {
                          final created = await rdSheet<String>(
                            context,
                            child: const _ProjectNameSheet(initialValue: '', rename: false),
                          );
                          if (created != null && context.mounted) {
                            await workspace.saveProject(created);
                            if (context.mounted) Navigator.of(context).pop();
                          }
                        },
                ),
              ),
              RdButton(
                l.rdManage,
                primary: false,
                full: false,
                onPressed: () {
                  Navigator.of(context).pop();
                  context.push('/settings/projects');
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class ProductProjectControls extends StatelessWidget {
  const ProductProjectControls({super.key, required this.runtime});
  final ProductRuntime runtime;
  Future<void> _name(BuildContext context, {bool rename = false}) async {
    final projectId = runtime.workspace.selectedProjectId;
    final initialValue =
        runtime.workspace.projectDraft.isNotEmpty && runtime.workspace.projectDraftId == (rename ? projectId : null)
        ? runtime.workspace.projectDraft
        : rename
        ? runtime.workspace.selected?.name ?? ''
        : '';
    final result = await rdSheet<String>(
      context,
      child: _ProjectNameSheet(initialValue: initialValue, rename: rename),
    );
    if (result != null && context.mounted && (!rename || runtime.workspace.selectedProjectId == projectId)) {
      await runtime.workspace.saveProject(result, id: rename ? projectId : null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = runtime.workspace, c = context.rd, l = context.l10n;
    final accent = c.dark ? c.limeBright : c.lime;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RdText(l.uxProjectsHelp, size: 13.5, color: c.muted),
        const SizedBox(height: 14),
        RdButton(
          l.productNewProject,
          key: const ValueKey('new-product-project'),
          icon: 'plus',
          onPressed: w.busy || w.loading || w.selected == null ? null : () => _name(context),
        ),
        const SizedBox(height: 16),
        if (w.projects.isNotEmpty)
          ListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: w.projects.length,
            itemBuilder: (context, index) {
              final project = w.projects[index];
              final selected = project.id == w.selectedProjectId;
              return Semantics(
                selected: selected,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    key: ValueKey('select-project-${project.id}'),
                    color: c.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(
                        color: selected ? accent.withValues(alpha: 0.7) : c.line,
                        width: selected ? 1.5 : 1,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: w.busy || w.loading ? null : () => w.selectProject(project.id),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Row(
                            spacing: 12,
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: selected ? accent.withValues(alpha: 0.14) : c.surface2,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  selected ? Icons.check_circle_rounded : Icons.folder_outlined,
                                  size: 19,
                                  color: selected ? accent : c.muted,
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    RdText(
                                      project.name,
                                      size: 16.5,
                                      height: 1.3,
                                      weight: FontWeight.w600,
                                      serif: true,
                                    ),
                                    if (project.isGeneral)
                                      RdText(l.rdDefaultSpace, size: 11.5, color: c.muted),
                                  ],
                                ),
                              ),
                              if (selected)
                                PopupMenuButton<String>(
                                  tooltip: l.projectOptionsA11y(project.name),
                                  enabled: !w.busy && !w.loading,
                                  color: c.surface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    side: BorderSide(color: c.line),
                                  ),
                                  icon: const RdIcon('more'),
                                  itemBuilder: (_) => [
                                    PopupMenuItem(value: 'rename', child: SmartText(l.productRename)),
                                    if (!project.isGeneral)
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: RdText(l.productDeleteProject2, color: c.red, weight: FontWeight.w600),
                                      ),
                                  ],
                                  onSelected: (action) async {
                                    if (w.selectedProjectId != project.id) return;
                                    if (action == 'rename') {
                                      await _name(context, rename: true);
                                      return;
                                    }
                                    final selectedId = project.id;
                                    final yes = await rdConfirm(
                                      context,
                                      title: l.productDeleteProject,
                                      message: l.productThisPermanentlyDeletesItsNotesConversationsAndKnowledge,
                                      confirm: l.productDelete,
                                      danger: true,
                                    );
                                    if (yes && context.mounted && w.selectedProjectId == selectedId) {
                                      await w.deleteProject();
                                    }
                                  },
                                )
                              else
                                RdIcon('chev', size: 16, color: c.muted),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        if (w.failure != null) ProductFailureView(w.failure!, onRetry: w.retryWorkspace),
      ],
    );
  }
}

class _ProjectNameSheet extends StatefulWidget {
  const _ProjectNameSheet({required this.initialValue, required this.rename});
  final String initialValue;
  final bool rename;
  @override
  State<_ProjectNameSheet> createState() => _ProjectNameSheetState();
}

class _ProjectNameSheetState extends State<_ProjectNameSheet> {
  final _formKey = GlobalKey<FormState>();
  late String _value = widget.initialValue;

  void _submit() {
    if (_formKey.currentState?.validate() ?? false) {
      Navigator.of(context).pop(_value.trim());
    }
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _formKey,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        RdText(
          widget.rename ? context.l10n.productRenameProject : context.l10n.productNewProject,
          size: 18,
          weight: FontWeight.w600,
        ),
        SmartInput(
          initialValue: widget.initialValue,
          autofocus: true,
          maxLength: 120,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(labelText: context.l10n.productName),
          validator: (v) => v == null || v.trim().isEmpty ? context.l10n.rdNameInvalid : null,
          onChanged: (v) => setState(() => _value = v),
          onSubmitted: (_) => _submit(),
        ),
        RdButton(context.l10n.productSave, onPressed: _submit),
        RdButton(context.l10n.productCancel, primary: false, onPressed: () => Navigator.of(context).pop()),
      ],
    ),
  );
}

class ProductProjectsScreen extends StatelessWidget {
  const ProductProjectsScreen({super.key});
  @override
  Widget build(BuildContext context) => ProductView(
    builder: (context, runtime) => RdPage(
      title: context.l10n.projectsTitle,
      back: () => context.canPop() ? context.pop() : context.go('/notes'),
      children: [ProductProjectControls(runtime: runtime)],
    ),
  );
}
