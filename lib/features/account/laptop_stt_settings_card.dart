import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/product_state_providers.dart';
import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_segments.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/smart_input.dart';
import '../../data/product/product_preferences.dart';
import '../../data/product/stt/laptop_stt_client.dart';
import '../../l10n/localizations.dart';

/// Compact Settings row that opens the opt-in Laptop Local STT modal sheet.
/// Keeps `ProductMeScreen` quiet and default Azure flows untouched.
class LaptopSttSettingsRow extends ConsumerWidget {
  const LaptopSttSettingsRow({super.key});

  Future<void> _openSheet(BuildContext context) => rdSheet<void>(
    context,
    child: const _LaptopSttSheet(),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(laptopSttSettingsProvider);
    final c = context.rd;
    final accent = c.dark ? c.limeBright : c.lime;
    return TextButton(
      key: const ValueKey('laptop-stt-settings-row'),
      onPressed: () => _openSheet(context),
      style: TextButton.styleFrom(
        foregroundColor: c.text,
        alignment: AlignmentDirectional.centerStart,
        minimumSize: const Size(44, 52),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      ),
      child: Row(
        spacing: 12,
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: settings.enabled ? accent.withValues(alpha: c.dark ? 0.14 : 0.10) : c.surface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: settings.enabled ? accent.withValues(alpha: 0.45) : c.line),
            ),
            child: Icon(Icons.graphic_eq_rounded, size: 18, color: settings.enabled ? accent : c.text),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                RdText(context.l10n.laptopSttTitle, size: 14.5, weight: FontWeight.w600, height: 1.25),
                RdText(
                  settings.isLan ? 'Wi-Fi LAN · Cohere live + 2B' : 'USB adb · Cohere live + 2B',
                  size: 11.5,
                  color: c.muted,
                  lines: 1,
                ),
              ],
            ),
          ),
          RdChip(settings.enabled ? 'On' : 'Off', small: true, selected: settings.enabled),
          RdIcon('chev', size: 16, color: c.muted),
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
  final TextEditingController _tokenController = TextEditingController();
  final FocusNode _urlFocus = FocusNode();
  final FocusNode _tokenFocus = FocusNode();
  String? _lastSyncedUrl;
  String? _lastSyncedToken;
  bool _testing = false;
  bool _hideToken = true;
  String? _statusLine;
  bool _statusOk = false;
  List<String> _readyBadges = const [];
  static const _adbReverseCmd = 'adb reverse tcp:8765 tcp:8765';
  static const _lanStartCmd = './tools/local_stt_server/start.sh --lan';
  static const _defaultLanHint = 'http://192.168.1.4:8765';

  Future<void> _copyAdbCommand() async {
    await Clipboard.setData(const ClipboardData(text: _adbReverseCmd));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Copied: adb reverse tcp:8765 tcp:8765'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 3),
        ),
      );
  }

  Future<void> _copyLanCommand() async {
    await Clipboard.setData(const ClipboardData(text: _lanStartCmd));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Copied: ./tools/local_stt_server/start.sh --lan'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 3),
        ),
      );
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    _urlFocus.dispose();
    _tokenFocus.dispose();
    super.dispose();
  }

  Future<void> _switchTransport(bool lan) async {
    final settings = ref.read(laptopSttSettingsProvider);
    final nextUrl = lan
        ? (settings.lanUrl.isNotEmpty ? settings.lanUrl : _defaultLanHint)
        : ProductPreferencesStore.defaultLaptopSttUrl;
    _urlController.text = nextUrl;
    _lastSyncedUrl = nextUrl;
    await ref.read(laptopSttSettingsProvider.notifier).saveUrl(
      nextUrl,
      lanUrl: lan ? nextUrl : settings.lanUrl,
      token: _tokenController.text.trim(),
    );
  }

  Future<void> _testConnection() async {
    final url = _urlController.text.trim().isEmpty
        ? ProductPreferencesStore.defaultLaptopSttUrl
        : _urlController.text.trim();
    final token = _tokenController.text.trim();
    final isLanUrl = LaptopSttClient.isPrivateLanUrl(url);
    setState(() {
      _testing = true;
      _statusLine = null;
    });
    try {
      await ref.read(laptopSttSettingsProvider.notifier).saveUrl(
        url,
        lanUrl: isLanUrl ? url : null,
        token: token,
      );
      final status = await ref.read(laptopSttClientProvider).health(url, token: token);
      if (!mounted) return;
      final vram = status.vramFreeMb == null ? '' : ' · ${status.vramFreeMb} MiB free VRAM';
      final badges = [
        if (status.liveModelReady) 'Nano · ${status.liveDevice.toUpperCase()}',
        if (status.refineModelReady) 'Cohere-2B · ${status.refineDevice.toUpperCase()}',
        if (status.vadReady) 'Silero VAD',
        if (status.lanEnabled) 'Wi-Fi LAN',
        if (status.authRequired) 'Token ON',
      ];
      final badToken = status.tokenValid == false || (isLanUrl && status.authRequired && token.isEmpty);
      setState(() {
        _statusOk = status.ok && !badToken;
        _readyBadges = badges;
        _statusLine = badToken
            ? 'Reachable, but pairing token is missing or wrong.'
            : (status.ok ? 'Connected$vram' : 'Server online, check models/ffmpeg');
      });
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _readyBadges = const [];
        _statusLine = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _readyBadges = const [];
        _statusLine = isLanUrl
            ? 'Unreachable over Wi-Fi. Run start.sh --lan and check phone Wi-Fi.'
            : 'Unreachable over USB. Run start.sh & adb reverse tcp:8765 tcp:8765.';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(laptopSttSettingsProvider);
    if (_lastSyncedUrl == null ||
        (_lastSyncedUrl != settings.url && (!_urlFocus.hasFocus || _urlController.text == _lastSyncedUrl))) {
      _urlController.text = settings.url;
      _lastSyncedUrl = settings.url;
    }
    if (_lastSyncedToken == null ||
        (_lastSyncedToken != settings.token && (!_tokenFocus.hasFocus || _tokenController.text == _lastSyncedToken))) {
      _tokenController.text = settings.token;
      _lastSyncedToken = settings.token;
    }
    final isLan = settings.isLan;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Row(
          children: [
            Expanded(
              child: RdText(
                context.l10n.laptopSttTitle,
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
          RdSegments<bool>(
            values: const {false: 'USB (adb)', true: 'Wi-Fi LAN'},
            selected: isLan,
            onChanged: _switchTransport,
          ),
          SmartInput(
            key: const ValueKey('laptop-stt-url-field'),
            controller: _urlController,
            focusNode: _urlFocus,
            content: InputContent.identifier,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: isLan ? 'Laptop Wi-Fi URL' : 'USB endpoint',
              hintText: isLan ? _defaultLanHint : ProductPreferencesStore.defaultLaptopSttUrl,
              isDense: true,
            ),
            onChanged: (value) {
              final trimmed = value.trim();
              if (trimmed.isEmpty) return;
              final lanInput = LaptopSttClient.isPrivateLanUrl(trimmed);
              ref.read(laptopSttSettingsProvider.notifier).saveUrl(
                trimmed,
                lanUrl: lanInput ? trimmed : null,
              );
            },
            onSubmitted: (value) => ref.read(laptopSttSettingsProvider.notifier).saveUrl(
              value,
              lanUrl: isLan ? value : null,
            ),
          ),
          SmartInput(
            key: const ValueKey('laptop-stt-token-field'),
            controller: _tokenController,
            focusNode: _tokenFocus,
            content: InputContent.identifier,
            obscureText: _hideToken,
            decoration: InputDecoration(
              labelText: 'Pairing token',
              hintText: isLan ? 'From start.sh --lan' : 'Optional for USB',
              isDense: true,
              suffixIcon: IconButton(
                tooltip: _hideToken ? context.l10n.rdShow : context.l10n.rdHide,
                onPressed: () => setState(() => _hideToken = !_hideToken),
                icon: Icon(_hideToken ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
              ),
            ),
            onChanged: (value) => ref.read(laptopSttSettingsProvider.notifier).saveToken(value),
            onSubmitted: (value) => ref.read(laptopSttSettingsProvider.notifier).saveToken(value),
          ),
          if (_statusLine != null)
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: context.rd.surface2,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (_statusOk ? context.rd.green : context.rd.red).withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Row(
                    spacing: 8,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _statusOk ? context.rd.green : context.rd.red,
                        ),
                      ),
                      Expanded(
                        child: RdText(
                          _statusLine!,
                          size: 12.5,
                          weight: FontWeight.w600,
                          color: _statusOk ? context.rd.green : context.rd.red,
                        ),
                      ),
                    ],
                  ),
                  if (_readyBadges.isNotEmpty)
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [for (final badge in _readyBadges) RdChip(badge, small: true)],
                    ),
                ],
              ),
            ),
          RdButton(
            _testing ? 'Checking...' : 'Test Connection',
            key: const ValueKey('laptop-stt-test-btn'),
            primary: false,
            onPressed: _testing ? null : _testConnection,
          ),
          if (!isLan)
            TextButton.icon(
              key: const ValueKey('laptop-stt-copy-adb'),
              onPressed: _copyAdbCommand,
              icon: const Icon(Icons.terminal, size: 16),
              label: const RdText(_adbReverseCmd, size: 12, direction: TextDirection.ltr),
            )
          else
            TextButton.icon(
              key: const ValueKey('laptop-stt-copy-lan'),
              onPressed: _copyLanCommand,
              icon: const Icon(Icons.wifi_rounded, size: 16),
              label: RdText(context.l10n.laptopSttLanCommand, size: 11.5, direction: TextDirection.ltr),
            ),
        ],
      ],
    );
  }
}
