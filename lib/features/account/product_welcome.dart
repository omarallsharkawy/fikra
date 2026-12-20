import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/redesign_tokens.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/widgets/smart_text.dart';
import '../../l10n/localizations.dart';

class ProductWelcome extends StatelessWidget {
  const ProductWelcome({
    super.key,
    required this.onSignup,
    required this.onLogin,
    required this.onSample,
    required this.onEmpty,
    required this.busy,
    this.preview = true,
  });
  final VoidCallback? onSignup, onLogin, onSample, onEmpty;
  final bool busy, preview;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _WelcomeSteps(),
      const SizedBox(height: 24),
      Semantics(
        header: true,
        child: RdText(
          context.l10n.rdTagl,
          size: 31,
          height: 1.2,
          weight: FontWeight.w600,
          serif: true,
          align: TextAlign.center,
        ),
      ),
      const SizedBox(height: 10),
      RdText(context.l10n.rdTag1, size: 15, color: context.rd.muted, align: TextAlign.center),
      const SizedBox(height: 28),
      RdButton(context.l10n.rdGs, key: const ValueKey('auth-start-signup'), onPressed: onSignup),
      const SizedBox(height: 10),
      RdButton(context.l10n.rdHave, key: const ValueKey('auth-start-login'), primary: false, onPressed: onLogin),
      if (preview) ...[
        const SizedBox(height: 24),
        RdButton(
          context.l10n.productPreviewSampleWorkspace,
          key: const ValueKey('fixture-reader'),
          primary: false,
          onPressed: onSample,
          loading: busy,
        ),
        TextButton(
          key: const ValueKey('fixture-other'),
          onPressed: onEmpty,
          child: SmartText(context.l10n.productPreviewSeparateEmptyAccount),
        ),
      ],
    ],
  );
}

class _WelcomeSteps extends StatefulWidget {
  const _WelcomeSteps();
  @override
  State<_WelcomeSteps> createState() => _WelcomeStepsState();
}

class _WelcomeStepsState extends State<_WelcomeSteps> {
  Timer? _timer;
  int _step = 0, _active = 0;
  bool? _animate;

  void _scheduleNext() {
    _timer?.cancel();
    if (_animate != true || !mounted) return;
    // Highlight each card for 900ms, then a 100ms pause before the next card.
    final showing = _active >= 0;
    _timer = Timer(Duration(milliseconds: showing ? 900 : 100), () {
      if (!mounted || _animate != true) return;
      setState(() {
        if (showing) {
          _active = -1;
        } else {
          _step = (_step + 1) % 3;
          _active = _step;
        }
      });
      _scheduleNext();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate = !MediaQuery.disableAnimationsOf(context) && TickerMode.valuesOf(context).enabled;
    if (_animate == animate) return;
    _animate = animate;
    _timer?.cancel();
    _step = 0;
    _active = animate ? 0 : -1;
    if (animate) _scheduleNext();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rd;
    final labels = [context.l10n.rdWr, context.l10n.rdLk, context.l10n.rdAs];
    final icons = ['file', 'wave', 'spark'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (var i = 0; i < 3; i++)
          AnimatedContainer(
            duration: _animate != true ? Duration.zero : const Duration(milliseconds: 220),
            margin: EdgeInsetsDirectional.only(
              start: i == 1 ? 26 : (i == 2 ? 12 : 0),
              end: i == 0 ? 26 : (i == 2 ? 12 : 0),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: c.dark ? c.surface2 : c.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _active == i ? (c.dark ? c.limeBright : c.lime) : c.line,
                width: _active == i ? 1.5 : 1,
              ),
              boxShadow: c.dark
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        offset: const Offset(0, 6),
                        blurRadius: 16,
                      ),
                    ],
            ),
            child: Row(
              spacing: 10,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _active == i
                        ? (c.dark ? c.limeBright : c.lime).withValues(alpha: 0.16)
                        : (i == 2 ? c.purpleSoft : c.surface2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: RdIcon(
                    icons[i],
                    size: 18,
                    color: _active == i ? (c.dark ? c.limeBright : c.lime) : (i == 2 ? c.purple : c.muted),
                  ),
                ),
                Expanded(
                  child: RdText(
                    labels[i],
                    size: 14.5,
                    weight: FontWeight.w600,
                    serif: i == 0,
                    color: c.text,
                  ),
                ),
                if (i == 1)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2.5,
                    children: [
                      for (final h in const [6.0, 14.0, 9.0, 17.0, 11.0, 7.0])
                        Container(
                          width: 2.5,
                          height: h,
                          decoration: BoxDecoration(
                            color: (_active == i ? (c.dark ? c.limeBright : c.lime) : c.muted).withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
