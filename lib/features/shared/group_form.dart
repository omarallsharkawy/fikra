import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/motion/pressable.dart';
import '../../core/motion/rolling_text.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/fikra_widgets.dart';
import '../../data/local/database.dart';
import 'note_groups.dart';

/// The longest group name the field takes.
const groupNameMaxLength = 40;

typedef NewGroup = ({String name, int? color, String? parentId});

/// Asks for a new group's name, an optional colour and an optional parent
/// among [projectId]'s top-level groups. Null when dismissed.
Future<NewGroup?> showNewGroupForm(BuildContext context, {required String projectId}) {
  return showFikraSheet<NewGroup>(
    context,
    title: context.l10n.newGroup,
    builder: (_) => _NewGroupSheet(projectId: projectId),
  );
}

class _NewGroupSheet extends ConsumerStatefulWidget {
  const _NewGroupSheet({required this.projectId});
  final String projectId;

  @override
  ConsumerState<_NewGroupSheet> createState() => _NewGroupSheetState();
}

class _NewGroupSheetState extends ConsumerState<_NewGroupSheet> {
  final TextEditingController _controller = TextEditingController();
  int? _color;
  String? _parentId;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, (name: name, color: _color, parentId: _parentId));
  }

  @override
  Widget build(BuildContext context) {
    final parents = [
      for (final g in ref.watch(groupsOfProjectProvider(widget.projectId)).value ?? const <NoteGroup>[])
        if (g.parentId == null) g,
    ];
    final name = _controller.text.trim();
    // A picked parent that stops being top-level meanwhile is kept, so
    // the repository refuses it with its message instead of the form
    // quietly making a top-level group.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FikraField(
          controller: _controller,
          hint: context.l10n.groupNameHint,
          icon: Icons.folder_copy_outlined,
          autofocus: true,
          maxLength: groupNameMaxLength,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 16),
        GroupColorPicker(selected: _color, onChanged: (c) => setState(() => _color = c)),
        if (parents.isNotEmpty) ...[
          const SizedBox(height: 16),
          SmartText(
            context.l10n.groupParentLabel,
            content: ReadOnlyContent.chrome,
            style: context.text.section,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceTag(
                key: const ValueKey('group-parent-none'),
                label: context.l10n.groupParentNone,
                selected: _parentId == null,
                onTap: () => setState(() => _parentId = null),
              ),
              for (final g in parents)
                ChoiceTag(
                  key: ValueKey('group-parent-${g.id}'),
                  label: g.name,
                  color: g.color,
                  selected: _parentId == g.id,
                  onTap: () => setState(() => _parentId = g.id),
                ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        FikraButton(
          key: const ValueKey('group-create'),
          // Large text: the button grows instead of clipping its label.
          growForText: true,
          label: context.l10n.create,
          onPressed: name.isEmpty ? null : _submit,
        ),
      ],
    );
  }
}

/// Asks for a group name (rename). Null when dismissed or unchanged-empty.
Future<String?> askGroupName(BuildContext context, {required String initial}) {
  return showFikraSheet<String>(
    context,
    title: context.l10n.renameGroup,
    builder: (_) => _RenameGroupSheet(initial: initial),
  );
}

class _RenameGroupSheet extends StatefulWidget {
  const _RenameGroupSheet({required this.initial});
  final String initial;

  @override
  State<_RenameGroupSheet> createState() => _RenameGroupSheetState();
}

class _RenameGroupSheetState extends State<_RenameGroupSheet> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final name = _controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FikraField(
          controller: _controller,
          hint: context.l10n.groupNameHint,
          icon: Icons.folder_copy_outlined,
          autofocus: true,
          maxLength: groupNameMaxLength,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 16),
        FikraButton(
          key: const ValueKey('group-rename-save'),
          // Large text: the button grows instead of clipping its label.
          growForText: true,
          label: context.l10n.save,
          onPressed: name.isEmpty ? null : _submit,
        ),
      ],
    );
  }
}

/// "No colour" and the four shades, each a 48 dp target named for screen
/// readers; the chosen one's name is written above them.
class GroupColorPicker extends StatelessWidget {
  const GroupColorPicker({super.key, required this.selected, required this.onChanged});
  final int? selected;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SmartText(
          context.l10n.groupColorLabel(groupColorName(context.l10n, selected)),
          key: const ValueKey('group-color-label'),
          style: context.text.section,
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          children: [
            for (final c in [null, ...groupColors])
              Pressable(
                key: ValueKey('group-color-${c ?? 'none'}'),
                onTap: () => onChanged(c),
                selected: c == selected,
                semanticLabel: groupColorName(context.l10n, c),
                minTarget: true,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: groupColor(context, c) ?? context.colors.chip,
                    border: Border.all(
                      color: c == selected ? context.colors.textPrimary : context.colors.line,
                      width: c == selected ? 2.5 : 1,
                    ),
                  ),
                  child: c == null
                      ? Icon(Icons.block_rounded, size: 18, color: context.colors.textSecondary)
                      : c == selected
                      ? Icon(Icons.check_rounded, size: 18, color: _groupCheckColor(context, c))
                      : null,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// The neutral shade can be lighter or darker than the canvas in either theme.
Color _groupCheckColor(BuildContext context, int color) {
  final bg = groupColor(context, color)!.computeLuminance();
  double ratio(Color fg) {
    final value = fg.computeLuminance();
    return value > bg ? (value + .05) / (bg + .05) : (bg + .05) / (value + .05);
  }

  final body = context.colors.textPrimary;
  final canvas = context.colors.canvas;
  return ratio(body) >= ratio(canvas) ? body : canvas;
}

/// A selectable tag that grows with large text instead of clipping, with an
/// optional group colour dot.
class ChoiceTag extends StatelessWidget {
  const ChoiceTag({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.color,
    this.semanticLabel,
  });
  final String label;
  final bool selected;

  /// Null disables the tag (the caller dims it).
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final int? color;

  /// Replaces the visible name for screen readers; the selected state and the
  /// long-press action are still exposed.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? context.colors.onBrandLime : context.colors.textPrimary;
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      selected: selected,
      semanticLabel: semanticLabel,
      minTarget: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? context.colors.brandLime : context.colors.chip,
          borderRadius: BorderRadius.circular(FikraRadius.full),
          border: selected ? null : Border.all(color: context.colors.line, width: FikraSpace.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[Icon(Icons.check_rounded, size: 16, color: fg), const SizedBox(width: 4)],
            if (color != null) ...[GroupDot(color: color), const SizedBox(width: 6)],
            Flexible(
              child: RollingText(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.text.chip.copyWith(color: fg, fontWeight: selected ? FontWeight.w700 : null),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
