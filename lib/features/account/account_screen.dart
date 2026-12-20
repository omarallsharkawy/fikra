import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/product_runtime.dart';
import '../../app/providers.dart';
import '../../data/product/models.dart';
import '../../l10n/localizations.dart';
import '../../core/widgets/fikra_widgets.dart';
import '../../core/widgets/redesign_segments.dart';
import '../../core/widgets/redesign_widgets.dart';
import '../../core/theme/redesign_tokens.dart';
import '../workspace/product_widgets.dart';
import 'google_identity.dart';
import 'session_controller.dart';
import 'profile_controller.dart';
import 'product_welcome.dart';
import 'product_auth_layout.dart';
import 'product_auth_feedback.dart';
import 'redesign_auth_field.dart';
import 'redesign_me_screen.dart';
import 'native_google_identity.dart';

class ProductAccountScreen extends StatefulWidget {
  const ProductAccountScreen({super.key});
  @override
  State<ProductAccountScreen> createState() => _ProductAccountScreenState();
}

class _ProductAccountScreenState extends State<ProductAccountScreen> {
  final _formKey = GlobalKey<FormState>();
  String _email = '', _password = '', _token = '', _name = '';
  bool _register = false, _loginForm = false, _nameTouched = false;
  bool get _validEmail => RegExp(r'^\S+@\S+\.\S+$').hasMatch(_email.trim());

  void _screen({required bool register, bool login = true}) {
    FocusScope.of(context).unfocus();
    setState(() {
      _register = register;
      _loginForm = login;
      _nameTouched = false;
      _password = '';
      _token = '';
    });
  }

  Future<void> _submit(Future<void> Function() action) async {
    FocusScope.of(context).unfocus();
    if (_formKey.currentState != null && !_formKey.currentState!.validate()) return;
    await action();
  }

  @override
  Widget build(BuildContext context) => ProductView(
    listenTo: (r) => [r.session, r.profile],
    builder: (context, r) {
      final s = r.session, l = context.l10n;
      if (s.stage == SessionStage.authenticated) return ProductMeScreen(runtime: r);
      final preview = s.repository.isDevelopment;
      final verifying = s.stage == SessionStage.awaitingVerification;
      final recovery = const [
        SessionStage.recoveryRequest,
        SessionStage.recoverySent,
        SessionStage.recoveryConfirm,
      ].contains(s.stage);
      final sent = s.stage == SessionStage.recoverySent;
      final reset = s.stage == SessionStage.recoveryConfirm;
      final welcome = !s.needsGoogleName && !verifying && !recovery && !_loginForm && !_register;
      final validCode = preview ? _token.isNotEmpty : RegExp(r'^[0-9]{6}$').hasMatch(_token);
      final passwordLength = _password.runes.length;
      final validPassword = passwordLength >= ((_register || reset) ? 5 : 1) && passwordLength <= 128;
      final enabled = !s.busy && !s.coolingDown;
      final googleIdentity = ProviderScope.containerOf(context).read(googleIdentityProvider);
      final (title, subtitle) = _resolveHeadings(l, s, verifying: verifying, recovery: recovery, sent: sent, reset: reset);
      final notice = _resolveNotice(l, s.notice, verifying: verifying);

      Future<void> authenticate() => _submit(() async {
        if (_register) {
          final address = _email, name = _name, epoch = s.epoch;
          await s.register(address, _password, name: name);
          if (mounted && s.epoch == epoch && s.stage == SessionStage.awaitingVerification && s.failure == null) {
            await r.profile.stageRegistration(address, name);
          }
        } else {
          await s.login(_email, _password);
        }
      });

      final body = <Widget>[
        if (notice != null) Semantics(liveRegion: true, child: RdText(notice, size: 13, color: context.rd.muted)),
        if (s.stage == SessionStage.expired)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: context.rd.purpleSoft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: context.rd.purple.withValues(alpha: 0.45)),
            ),
            child: Row(
              spacing: 8,
              children: [
                Icon(Icons.info_outline, size: 18, color: context.rd.purple),
                Expanded(child: RdText(l.productYourSessionExpiredSignInAgain, size: 13.5, color: context.rd.text)),
              ],
            ),
          ),
        if (s.needsGoogleName)
          _GoogleNameStep(
            name: _name,
            enabled: enabled,
            busy: s.busy,
            failure: s.failure,
            onNameChanged: (v) => setState(() => _name = v),
            onSubmit: () => _submit(() => s.completeGoogleName(_name)),
            onCancel: () {
              r.profile.clearFailure();
              s.show(SessionStage.unauthenticated);
            },
          )
        else if (welcome)
          _AuthWelcomeStep(
            session: s,
            preview: preview,
            enabled: enabled,
            googleIdentity: googleIdentity,
            onSignup: () {
              _screen(register: true);
              r.profile.clearFailure();
              s.show(s.stage);
            },
            onLogin: () {
              _screen(register: false);
              r.profile.clearFailure();
              s.show(s.stage);
            },
            onGoogle: () {
              FocusScope.of(context).unfocus();
              s.googleWith(googleIdentity);
            },
          )
        else
          _AuthFormStep(
            formKey: _formKey,
            runtime: r,
            googleIdentity: googleIdentity,
            register: _register,
            verifying: verifying,
            recovery: recovery,
            sent: sent,
            reset: reset,
            preview: preview,
            enabled: enabled,
            name: _name,
            email: _email,
            password: _password,
            token: _token,
            nameTouched: _nameTouched,
            validEmail: _validEmail,
            validPassword: validPassword,
            validCode: validCode,
            onNameChanged: (v) => setState(() {
              _name = v;
              _nameTouched = true;
            }),
            onEmailChanged: (v) => setState(() => _email = v),
            onPasswordChanged: (v) => setState(() => _password = v),
            onTokenChanged: (v) => setState(() => _token = v),
            onForgot: () {
              _screen(register: false);
              s.show(SessionStage.recoveryRequest);
            },
            onVerify: () => _submit(() async {
              await s.verify(_token);
              if (mounted && s.stage == SessionStage.unauthenticated) _screen(register: false);
            }),
            onConfirmRecovery: () => _submit(() async {
              await s.confirmRecovery(_token, _password);
              if (mounted && s.stage == SessionStage.unauthenticated) _screen(register: false);
            }),
            onRequestRecovery: () => _submit(() => s.recover(_email)),
            onBackToSignIn: () {
              _screen(register: false);
              s.show(SessionStage.unauthenticated);
            },
            onAuthenticate: authenticate,
            onGoogle: () {
              FocusScope.of(context).unfocus();
              s.googleWith(googleIdentity);
            },
            onToggleMode: () {
              _screen(register: !_register);
              r.profile.clearFailure();
              s.show(s.stage);
            },
          ),
      ];

      return ProductAuthLayout(
        key: ValueKey((welcome, verifying, recovery, reset, _register, s.needsGoogleName)),
        title: title,
        subtitle: welcome ? null : subtitle,
        welcome: welcome,
        onBack: enabled
            ? () {
                r.profile.clearFailure();
                if (s.needsGoogleName) {
                  s.show(SessionStage.unauthenticated);
                  return;
                }
                _screen(register: false, login: verifying || recovery);
                s.show(verifying || recovery ? SessionStage.unauthenticated : s.stage);
              }
            : null,
        children: body,
      );
    },
  );

  (String, String) _resolveHeadings(
    AppLocalizations l,
    SessionController s, {
    required bool verifying,
    required bool recovery,
    required bool sent,
    required bool reset,
  }) {
    final title = s.needsGoogleName
        ? l.rdNm
        : verifying
        ? l.uxVerifyTitle
        : reset
        ? l.uxResetTitle
        : sent
        ? l.uxRecoverySentTitle
        : recovery
        ? l.uxRecoveryTitle
        : _register
        ? l.rdMk
        : l.rdWb;
    final subtitle = verifying
        ? l.apiVerifyHint
        : reset
        ? l.apiResetHint
        : sent
        ? l.authRecoverySentHint
        : recovery
        ? l.authRecoveryHint
        : _register
        ? l.rdMks
        : l.rdWbs;
    return (title, subtitle);
  }

  String? _resolveNotice(AppLocalizations l, String? code, {required bool verifying}) => switch (code) {
    'verified' => l.apiVerified,
    'reset' => l.apiResetComplete,
    'localLogout' || 'logout' => l.apiSignedOut,
    'verificationRequested' => verifying ? null : l.apiCodeAcknowledgment,
    _ => null,
  };
}

class _GoogleNameStep extends StatelessWidget {
  const _GoogleNameStep({
    required this.name,
    required this.enabled,
    required this.busy,
    required this.failure,
    required this.onNameChanged,
    required this.onSubmit,
    required this.onCancel,
  });
  final String name;
  final bool enabled, busy;
  final ProductFailure? failure;
  final ValueChanged<String> onNameChanged;
  final VoidCallback onSubmit, onCancel;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        RdText(l.rdNm, size: 18, weight: FontWeight.w600),
        RedesignAuthField(
          key: const ValueKey('google-name'),
          value: name,
          label: l.rdNm,
          onChanged: onNameChanged,
          enabled: enabled,
          autofillHints: const [AutofillHints.givenName],
          inputFormatters: [LengthLimitingTextInputFormatter(40)],
          validator: (v) => ProfileController.validName(v ?? '') ? null : l.rdNameInvalid,
        ),
        if (failure != null) ProductAuthFeedback(failure!),
        RdButton(
          l.uiContinueGoogle,
          key: const ValueKey('google-name-submit'),
          loading: busy,
          onPressed: enabled && ProfileController.validName(name) ? onSubmit : null,
        ),
        _AuthLink(l.productCancel, onPressed: enabled ? onCancel : null),
      ],
    );
  }
}

class _AuthWelcomeStep extends StatelessWidget {
  const _AuthWelcomeStep({
    required this.session,
    required this.preview,
    required this.enabled,
    required this.googleIdentity,
    required this.onSignup,
    required this.onLogin,
    required this.onGoogle,
  });
  final SessionController session;
  final bool preview, enabled;
  final GoogleIdentity googleIdentity;
  final VoidCallback onSignup, onLogin, onGoogle;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        ProductWelcome(
          busy: session.busy,
          preview: preview,
          onSignup: enabled ? onSignup : null,
          onLogin: enabled ? onLogin : null,
          onSample: enabled ? () => session.login('reader@example.invalid', 'fixture-only') : null,
          onEmpty: enabled ? () => session.login('other@example.invalid', 'fixture-only') : null,
        ),
        if (!preview && googleIdentity.available) ...[
          const SizedBox(height: 10),
          RdButton(
            l.uiContinueGoogle,
            key: const ValueKey('google-sign-in'),
            primary: false,
            loading: session.googleActive,
            onPressed: enabled ? onGoogle : null,
          ),
          RdText(l.authGoogleHint, size: 12, color: context.rd.muted, align: TextAlign.center),
        ],
        if (session.failure != null) ProductAuthFeedback(session.failure!),
      ],
    );
  }
}

class _AuthFormStep extends StatelessWidget {
  const _AuthFormStep({
    required this.formKey,
    required this.runtime,
    required this.googleIdentity,
    required this.register,
    required this.verifying,
    required this.recovery,
    required this.sent,
    required this.reset,
    required this.preview,
    required this.enabled,
    required this.name,
    required this.email,
    required this.password,
    required this.token,
    required this.nameTouched,
    required this.validEmail,
    required this.validPassword,
    required this.validCode,
    required this.onNameChanged,
    required this.onEmailChanged,
    required this.onPasswordChanged,
    required this.onTokenChanged,
    required this.onForgot,
    required this.onVerify,
    required this.onConfirmRecovery,
    required this.onRequestRecovery,
    required this.onBackToSignIn,
    required this.onAuthenticate,
    required this.onGoogle,
    required this.onToggleMode,
  });

  final GlobalKey<FormState> formKey;
  final ProductRuntime runtime;
  final GoogleIdentity googleIdentity;
  final bool register, verifying, recovery, sent, reset, preview, enabled, nameTouched;
  final bool validEmail, validPassword, validCode;
  final String name, email, password, token;
  final ValueChanged<String> onNameChanged, onEmailChanged, onPasswordChanged, onTokenChanged;
  final VoidCallback onForgot, onVerify, onConfirmRecovery, onRequestRecovery, onBackToSignIn;
  final VoidCallback onAuthenticate, onGoogle, onToggleMode;

  @override
  Widget build(BuildContext context) {
    final s = runtime.session, l = context.l10n;
    return Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (register && !verifying && !recovery)
            RedesignAuthField(
              key: const ValueKey('account-name'),
              value: name,
              label: l.rdNm,
              onChanged: onNameChanged,
              enabled: !s.busy,
              autofillHints: const [AutofillHints.givenName],
              inputFormatters: [LengthLimitingTextInputFormatter(40)],
              validator: (v) => ProfileController.validName(v ?? '') ? null : l.rdNameInvalid,
            ),
          if (!verifying && !reset && !sent)
            RedesignAuthField(
              key: const ValueKey('account-email'),
              value: email,
              label: l.rdEm,
              onChanged: onEmailChanged,
              enabled: !s.busy,
              content: InputContent.identifier,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              action: recovery ? TextInputAction.done : TextInputAction.next,
              validator: (v) => RegExp(r'^\S+@\S+\.\S+$').hasMatch((v ?? '').trim()) ? null : l.rdEmerr,
            ),
          if (verifying || reset) ...[
            RdText(s.email, size: 13.5, weight: FontWeight.w500, color: context.rd.muted, direction: TextDirection.ltr),
            if (preview)
              RedesignAuthField(
                key: const ValueKey('account-token'),
                value: token,
                label: l.productFixtureActionToken,
                onChanged: onTokenChanged,
                enabled: !s.busy,
                content: InputContent.identifier,
                autofillHints: const [AutofillHints.oneTimeCode],
                action: reset ? TextInputAction.next : TextInputAction.done,
                validator: (v) => (v ?? '').isNotEmpty ? null : l.apiSixDigitCode,
              )
            else
              _OtpSixBoxField(
                key: const ValueKey('account-token'),
                value: token,
                enabled: !s.busy,
                label: l.apiSixDigitCode,
                action: reset ? TextInputAction.next : TextInputAction.done,
                onChanged: onTokenChanged,
                validator: (v) => RegExp(r'^[0-9]{6}$').hasMatch(v ?? '') ? null : l.apiSixDigitCode,
              ),
          ],
          if ((!verifying && !recovery) || reset)
            RedesignAuthField(
              key: const ValueKey('account-password'),
              value: password,
              label: reset ? l.apiNewPassword : l.rdPw,
              password: true,
              onChanged: onPasswordChanged,
              enabled: !s.busy,
              content: InputContent.identifier,
              action: TextInputAction.done,
              autofillHints: [reset || register ? AutofillHints.newPassword : AutofillHints.password],
              validator: (v) {
                final len = (v ?? '').runes.length;
                final minLen = (register || reset) ? 5 : 1;
                return len >= minLen && len <= 128 ? null : l.rdPw;
              },
            ),
          if (register && !verifying && !recovery) _PasswordStrength(value: password),
          if (!verifying && !recovery && !register)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: _AuthLink(l.rdFg, onPressed: enabled ? onForgot : null),
            ),
          _AuthValidationBanner(
            sessionFailure: s.failure,
            profileFailure: runtime.profile.failure,
            showClientErrors: !verifying && !reset && !sent,
            invalidEmail: email.isNotEmpty && !validEmail,
            invalidName: register && !recovery && !ProfileController.validName(name) && (nameTouched || (validEmail && validPassword)),
          ),
          if (verifying) ...[
            RdButton(
              l.apiVerifyEmail,
              key: const ValueKey('verify-email'),
              loading: s.busy,
              onPressed: enabled && validCode ? onVerify : null,
            ),
            RdText(l.apiSpamHint, size: 12.5, color: context.rd.muted, align: TextAlign.center),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              children: [
                _AuthLink(l.apiResendCode, onPressed: enabled ? s.resend : null),
                _AuthLink(l.apiChangeEmail, onPressed: enabled ? onBackToSignIn : null),
              ],
            ),
          ] else if (recovery) ...[
            if (sent) ...[
              RdText(l.apiRecoveryAcknowledgment, color: context.rd.muted),
              RdButton(l.apiHaveCode, onPressed: enabled ? () => s.show(SessionStage.recoveryConfirm) : null),
            ] else if (reset) ...[
              RdButton(
                l.uxResetPassword,
                loading: s.busy,
                onPressed: enabled && validCode && validPassword ? onConfirmRecovery : null,
              ),
              _AuthLink(l.apiResendCode, onPressed: enabled ? () => s.recover(s.email) : null),
            ] else
              RdButton(
                l.uxRequestReset,
                loading: s.busy,
                onPressed: enabled && validEmail ? onRequestRecovery : null,
              ),
            _AuthLink(l.productBackToSignIn, onPressed: enabled ? onBackToSignIn : null),
          ] else ...[
            RdButton(
              register ? l.rdMk : l.rdLi,
              key: const ValueKey('account-submit'),
              loading: s.busy && !s.googleActive,
              onPressed: enabled && validEmail && validPassword && (!register || ProfileController.validName(name))
                  ? onAuthenticate
                  : null,
            ),
            if (!preview && googleIdentity.available) ...[
              const SizedBox(height: 10),
              RdButton(
                l.uiContinueGoogle,
                key: const ValueKey('google-sign-in'),
                primary: false,
                loading: s.googleActive,
                onPressed: enabled ? onGoogle : null,
              ),
              RdText(l.authGoogleHint, size: 12, color: context.rd.muted, align: TextAlign.center),
            ],
            if (register) RdText(l.rdTerms, size: 12.5, color: context.rd.muted, align: TextAlign.center),
            _AuthLink(register ? l.rdAh : l.rdNw, onPressed: enabled ? onToggleMode : null),
          ],
        ],
      ),
    );
  }
}

class _AuthValidationBanner extends StatelessWidget {
  const _AuthValidationBanner({
    required this.sessionFailure,
    required this.profileFailure,
    required this.showClientErrors,
    required this.invalidEmail,
    required this.invalidName,
  });
  final ProductFailure? sessionFailure, profileFailure;
  final bool showClientErrors, invalidEmail, invalidName;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (sessionFailure != null) return ProductAuthFeedback(sessionFailure!);
    if (profileFailure != null) return ProductFailureView(profileFailure!);
    if (!showClientErrors) return const SizedBox.shrink();
    if (invalidEmail) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 22),
        child: Semantics(liveRegion: true, child: RdText(l.rdEmerr, size: 13, color: context.rd.red)),
      );
    }
    if (invalidName) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 22),
        child: Semantics(liveRegion: true, child: RdText(l.rdNameInvalid, size: 13, color: context.rd.red)),
      );
    }
    return const SizedBox(height: 22);
  }
}

class _AuthLink extends StatelessWidget {
  const _AuthLink(this.label, {this.onPressed});
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: context.rd.blue,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(44, 44),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: RdTokens.style(context),
    ),
    onPressed: onPressed,
    child: SmartText(label, textAlign: TextAlign.center),
  );
}

class _PasswordStrength extends StatelessWidget {
  const _PasswordStrength({required this.value});
  final String value;
  @override
  Widget build(BuildContext context) {
    final n = value.runes.length;
    final s = n < 5
        ? 0
        : n >= 8 && RegExp(r'\d').hasMatch(value)
        ? 3
        : n >= 8
        ? 2
        : 1;
    final c = [context.rd.surface2, context.rd.red, context.rd.orange, context.rd.green][s];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Row(
          spacing: 4,
          children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: i < s ? c : context.rd.surface2,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
          ],
        ),
        RdText(
          [context.l10n.rdPwh, context.l10n.rdS1, context.l10n.rdS2, context.l10n.rdS3][s],
          size: 13,
          color: context.rd.muted,
        ),
      ],
    );
  }
}

class _ProductPreferences extends ConsumerWidget {
  const _ProductPreferences();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = ref.watch(appThemeProvider).value ?? AppTheme.system;
    final language = ref.watch(appLanguageProvider).value ?? AppLanguage.en;
    return RdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RdText(l.rdLang, weight: FontWeight.w600),
          RdSegments<AppLanguage>(
            values: {
              AppLanguage.system: l.languageSystem,
              AppLanguage.ar: l.languageArabic,
              AppLanguage.en: l.languageEnglish,
            },
            selected: language,
            onChanged: (value) => runAction(context, () => ref.read(settingsRepoProvider).setLanguage(value)),
          ),
          RdText(l.rdTheme, weight: FontWeight.w600),
          RdSegments<AppTheme>(
            values: {AppTheme.light: l.rdLight, AppTheme.dark: l.rdDark, AppTheme.system: l.rdSys},
            selected: theme,
            onChanged: (value) => runAction(context, () => ref.read(settingsRepoProvider).setTheme(value)),
          ),
        ],
      ),
    );
  }
}

class ProductSettingsScreen extends StatelessWidget {
  const ProductSettingsScreen({super.key});
  @override
  Widget build(BuildContext context) => RdPage(
    title: context.l10n.uiSettings,
    back: () => context.canPop() ? context.pop() : context.go('/notes'),
    children: [
      RdCard(
        key: const ValueKey('manage-product-projects'),
        onTap: () => context.push('/settings/projects'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            spacing: 12,
            children: [
              const RdIcon('file'),
              Expanded(child: RdText(context.l10n.projectsTitle, weight: FontWeight.w500)),
              RdIcon('chev', color: context.rd.muted),
            ],
          ),
        ),
      ),
      const _ProductPreferences(),
    ],
  );
}

/// Stitch v2 6-box LTR digit grid backed by a single TextFormField so pasting,
/// autofill, backspace, accessibility, and widget tests work seamlessly.
class _OtpSixBoxField extends StatefulWidget {
  const _OtpSixBoxField({
    super.key,
    required this.value,
    required this.enabled,
    required this.label,
    required this.action,
    required this.onChanged,
    this.validator,
  });
  final String value, label;
  final bool enabled;
  final TextInputAction action;
  final ValueChanged<String> onChanged;
  final FormFieldValidator<String>? validator;

  @override
  State<_OtpSixBoxField> createState() => _OtpSixBoxFieldState();
}

class _OtpSixBoxFieldState extends State<_OtpSixBoxField> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(_OtpSixBoxField old) {
    super.didUpdateWidget(old);
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rd;
    final digits = _controller.text;
    final activeIndex = digits.length.clamp(0, 5);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: GestureDetector(
        onTap: widget.enabled ? _focus.requestFocus : null,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Row(
              spacing: 8,
              children: [
                for (var i = 0; i < 6; i++)
                  Expanded(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _focus.hasFocus && i == activeIndex
                              ? (c.dark ? c.limeBright : c.lime)
                              : (i < digits.length ? c.googleBorder : c.line),
                          width: _focus.hasFocus && i == activeIndex ? 2 : 1,
                        ),
                      ),
                      child: RdText(
                        i < digits.length ? digits[i] : '',
                        size: 21,
                        weight: FontWeight.w700,
                        height: 1.2,
                        color: c.text,
                      ),
                    ),
                  ),
              ],
            ),
            Opacity(
              opacity: 0.01,
              child: SmartInput(
                controller: _controller,
                focusNode: _focus,
                enabled: widget.enabled,
                content: InputContent.identifier,
                keyboardType: TextInputType.number,
                textInputAction: widget.action,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                validator: widget.validator,
                onChanged: (v) {
                  setState(() {});
                  widget.onChanged(v);
                },
                decoration: InputDecoration(
                  labelText: widget.label,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorStyle: const TextStyle(height: 0.01, fontSize: 0),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
