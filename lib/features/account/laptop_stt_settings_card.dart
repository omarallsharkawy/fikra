import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/product_state_providers.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_segments.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/smart_input.dart';
import '../../data/product/product_preferences.dart';
import '../../l10n/localizations.dart';

/// Compact Settings row that opens the opt-in Laptop Local STT modal sheet.
/// Keeps `ProductMeScreen` quiet and default Azure flows untouched.
class LaptopSttSettingsRow extends ConsumerWidget {
  const LaptopSttSettingsRow({super.key});

  Future<void> _openSheet(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.rd.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (sheetContext) => const _LaptopSttSheet(),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(laptopSttSettingsProvider);
    return TextButton(
      key: const ValueKey('laptop-stt-settings-row'),
      onPressed: () => _openSheet(context),
      style: TextButton.styleFrom(
        foregroundColor: context.rd.text,
        alignment: AlignmentDirectional.centerStart,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: Row(
        spacing: 12,
        children: [
          Icon(Icons.graphic_eq, size: 22, color: settings.enabled ? context.rd.purple : context.rd.text),
          Expanded(child: RdText(context.l10n.laptopSttTitle)),
          RdText(settings.enabled ? 'On' : 'Off', size: 12, color: settings.enabled ? context.rd.purple : context.rd.muted),
        ],
      ),
    );
  }
}

class _LaptopSttSheet extends ConsumerStatefulWidget {
  const _LaptopSttSheet();

  @override
  ConsumerState<_LaptopSttSheet> createState() => _LaptopSttSheetState();
}

class _LaptopSttSheetState extends ConsumerState<_LaptopSttSheet> {
  final TextEditingController _urlController = TextEditingController();
  bool _syncedInitial = false;
  bool _testing = false;
  String? _statusLine;
  bool _statusOk = false;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    final url = _urlController.text.trim().isEmpty
        ? ProductPreferencesStore.defaultLaptopSttUrl
        : _urlController.text.trim();
    setState(() {
      _testing = true;
      _statusLine = null;
    });
    try {
      await ref.read(laptopSttSettingsProvider.notifier).saveUrl(url);
      final status = await ref.read(laptopSttClientProvider).health(url);
      if (!mounted) return;
      final vram = status.vramFreeMb == null ? '' : ' · ${status.vramFreeMb} MiB free';
      final models = [
        if (status.liveModelReady) 'Nano(${status.liveDevice.toUpperCase()})',
        if (status.refineModelReady) 'Cohere-2B(${status.refineDevice.toUpperCase()})',
        if (status.vadReady) 'VAD',
      ].join(' + ');
      setState(() {
        _statusOk = status.ok;
        _statusLine = status.ok ? 'Connected · $models$vram' : 'Server online, check models/ffmpeg';
      });
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _statusLine = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _statusLine = 'Unreachable. Start server & run: adb reverse tcp:8765 tcp:8765';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(laptopSttSettingsProvider);
    if (!_syncedInitial) {
      _syncedInitial = true;
      _urlController.text = settings.url;
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 20, 16, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          RdText(context.l10n.laptopSttTitle, size: 17, weight: FontWeight.w700),
          RdText(
            context.l10n.laptopSttSubtitle,
            size: 13,
            color: context.rd.muted,
          ),
          RdSegments<bool>(
            values: const {false: 'Off', true: 'On'},
            selected: settings.enabled,
            onChanged: (value) => ref.read(laptopSttSettingsProvider.notifier).setEnabled(value),
          ),
          if (settings.enabled) ...[
            SmartInput(
              key: const ValueKey('laptop-stt-url-field'),
              controller: _urlController,
              content: InputContent.identifier,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Laptop STT endpoint',
                hintText: ProductPreferencesStore.defaultLaptopSttUrl,
                isDense: true,
              ),
              onSubmitted: (value) => ref.read(laptopSttSettingsProvider.notifier).saveUrl(value),
            ),
            RdButton(
              _testing ? 'Checking...' : 'Test Connection',
              key: const ValueKey('laptop-stt-test-btn'),
              primary: false,
              onPressed: _testing ? null : _testConnection,
            ),
            if (_statusLine != null)
              RdText(
                _statusLine!,
                size: 12,
                color: _statusOk ? context.rd.green : context.rd.red,
              ),
          ],
        ],
      ),
    );
  }
}
