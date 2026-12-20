import '../../l10n/localizations.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/product_runtime.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/fikra_widgets.dart';
import '../../core/widgets/redesign_widgets.dart';
import 'product_widgets.dart';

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
