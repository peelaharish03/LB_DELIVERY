import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pinput/pinput.dart';
import 'package:smart_auth/smart_auth.dart';

/// How the OTP is picked up from the incoming SMS on Android.
///
/// iOS always uses the keyboard's "From Messages" suggestion
/// ([AutofillHints.oneTimeCode]) and ignores this setting.
enum OtpAutofillMode {
  /// SMS Retriever API: fully automatic, no permission, no dialog.
  /// The SMS MUST end with the app's 11-character hash.
  smsRetriever,

  /// SMS User Consent API: works with any SMS template, the user taps
  /// "Allow" once on a system bottom sheet.
  userConsent,

  /// No Android autofill (manual entry / paste only).
  none,
}

/// Reusable OTP input with SMS autofill (Android + iOS), auto-submit,
/// paste support and a resend button with cooldown.
///
/// Dependencies: `pinput` (^6.0.2) and `smart_auth` (^3.2.0). No SMS
/// permissions are required.
class OtpInputField extends StatefulWidget {
  const OtpInputField({
    super.key,
    required this.onCompleted,
    this.length = 6,
    this.androidAutofillMode = OtpAutofillMode.smsRetriever,
    this.userConsentSenderPhoneNumber,
    this.onResend,
    this.resendCooldown = const Duration(seconds: 30),
    this.controller,
    this.focusNode,
    this.onChanged,
    this.enabled = true,
    this.autofocus = false,
    this.errorText,
    this.defaultPinTheme,
    this.focusedPinTheme,
    this.submittedPinTheme,
    this.errorPinTheme,
    this.resendTextStyle,
    this.resendActionColor,
    this.resendBuilder,
  });

  /// Called once all digits are entered (typed, pasted or autofilled).
  final ValueChanged<String> onCompleted;

  final int length;
  final OtpAutofillMode androidAutofillMode;

  /// Only for [OtpAutofillMode.userConsent]: restricts the consent prompt to
  /// SMS from this sender. Leave null to accept any sender.
  final String? userConsentSenderPhoneNumber;

  /// Triggers a new OTP. Return true when the OTP was sent successfully;
  /// the cooldown then restarts. If null, no resend UI is shown.
  final Future<bool> Function()? onResend;
  final Duration resendCooldown;

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final bool autofocus;

  /// When non-null the field is shown in its error state with this text.
  final String? errorText;

  final PinTheme? defaultPinTheme;
  final PinTheme? focusedPinTheme;
  final PinTheme? submittedPinTheme;
  final PinTheme? errorPinTheme;

  final TextStyle? resendTextStyle;
  final Color? resendActionColor;

  /// Fully custom resend UI. [onResend] is null while the cooldown runs or a
  /// resend is in flight.
  final Widget Function(
    BuildContext context,
    int secondsLeft,
    VoidCallback? onResend,
  )? resendBuilder;

  /// Prints the SMS Retriever app hash to the console (Android only).
  ///
  /// The value depends on the certificate the running build is signed with,
  /// so a debug build prints the debug hash. Use the script in
  /// `scripts/sms_app_hash.sh` for release / Play App Signing hashes.
  static Future<String?> logAppSignature() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    final res = await SmartAuth.instance.getAppSignature();
    debugPrint('OtpInputField: SMS Retriever app hash = ${res.data}');
    return res.data;
  }

  @override
  State<OtpInputField> createState() => _OtpInputFieldState();
}

class _OtpInputFieldState extends State<OtpInputField> {
  final SmartAuth _smartAuth = SmartAuth.instance;

  TextEditingController? _ownController;
  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());

  Timer? _cooldownTimer;
  int _secondsLeft = 0;
  bool _resending = false;

  /// Incremented on every (re)start/stop so results from a stale listener
  /// (e.g. one replaced by a resend) are ignored.
  int _listenSession = 0;

  bool get _autofillSupported =>
      !kIsWeb &&
      Platform.isAndroid &&
      widget.androidAutofillMode != OtpAutofillMode.none;

  @override
  void initState() {
    super.initState();
    // The OTP was just sent when this screen opened.
    _startCooldown();
    _startListening();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _stopListening();
    _ownController?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- Android

  Future<void> _startListening() async {
    if (!_autofillSupported) return;

    await _stopListening();
    final session = ++_listenSession;
    // Matches exactly [length] digits, not part of a longer number.
    final matcher = '(?<!\\d)\\d{${widget.length}}(?!\\d)';

    final SmartAuthResult<SmartAuthSms> res;
    if (widget.androidAutofillMode == OtpAutofillMode.smsRetriever) {
      res = await _smartAuth.getSmsWithRetrieverApi(matcher: matcher);
    } else {
      res = await _smartAuth.getSmsWithUserConsentApi(
        matcher: matcher,
        senderPhoneNumber: widget.userConsentSenderPhoneNumber,
      );
    }

    if (!mounted || session != _listenSession) return;

    final code = res.data?.code;
    if (code != null && code.length == widget.length) {
      // Setting the text triggers Pinput.onCompleted -> auto-submit.
      _controller.setText(code);
      return;
    }

    // Timeout (the Retriever/Consent APIs give up after 5 minutes), user
    // tapped "Deny", or Play Services unavailable. Don't loop: manual entry
    // and paste keep working, and Resend starts a fresh listener.
    debugPrint(
      'OtpInputField: SMS listener ended without a code '
      '(canceled: ${res.isCanceled}, error: ${res.error})',
    );
  }

  Future<void> _stopListening() async {
    if (!_autofillSupported) return;
    _listenSession++;
    if (widget.androidAutofillMode == OtpAutofillMode.smsRetriever) {
      await _smartAuth.removeSmsRetrieverApiListener();
    } else {
      await _smartAuth.removeUserConsentApiListener();
    }
  }

  // ----------------------------------------------------------------- Resend

  void _startCooldown() {
    if (widget.onResend == null) return;
    _cooldownTimer?.cancel();
    _secondsLeft = widget.resendCooldown.inSeconds;
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      setState(() => _secondsLeft--);
      if (_secondsLeft <= 0) timer.cancel();
    });
  }

  Future<void> _handleResend() async {
    if (_resending || _secondsLeft > 0) return;
    setState(() => _resending = true);
    _controller.clear();
    // Start listening before the request so a fast SMS isn't missed.
    unawaited(_startListening());

    final sent = await widget.onResend!();
    if (!mounted) return;
    setState(() => _resending = false);
    if (sent) setState(_startCooldown);
  }

  // --------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;

    final defaultTheme = widget.defaultPinTheme ??
        PinTheme(
          width: 48,
          height: 52,
          textStyle: theme.textTheme.titleLarge,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.dividerColor),
          ),
        );

    final pinput = Pinput(
      length: widget.length,
      controller: _controller,
      focusNode: widget.focusNode,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      keyboardType: TextInputType.number,
      // iOS: shows the code from Messages in the QuickType bar.
      autofillHints: const [AutofillHints.oneTimeCode],
      // Accept digits only, also for pasted text.
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: widget.onChanged,
      onCompleted: widget.onCompleted,
      forceErrorState: widget.errorText != null,
      errorText: widget.errorText,
      defaultPinTheme: defaultTheme,
      focusedPinTheme: widget.focusedPinTheme ??
          defaultTheme.copyBorderWith(border: Border.all(color: primary)),
      submittedPinTheme: widget.submittedPinTheme,
      errorPinTheme: widget.errorPinTheme ??
          defaultTheme.copyBorderWith(
            border: Border.all(color: theme.colorScheme.error),
          ),
    );

    if (widget.onResend == null) return pinput;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        pinput,
        const SizedBox(height: 18),
        _buildResend(context),
      ],
    );
  }

  Widget _buildResend(BuildContext context) {
    final canResend = !_resending && _secondsLeft <= 0;
    final onTap = canResend ? _handleResend : null;
    if (widget.resendBuilder != null) {
      return widget.resendBuilder!(context, _secondsLeft, onTap);
    }

    final style = widget.resendTextStyle ??
        Theme.of(context).textTheme.bodyMedium!.copyWith(color: Colors.grey);
    final actionColor =
        widget.resendActionColor ?? Theme.of(context).colorScheme.primary;

    if (_resending) {
      return SizedBox(
        height: 20,
        width: 20,
        child: CircularProgressIndicator(strokeWidth: 2, color: actionColor),
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text("Didn't receive it? ", style: style),
        if (_secondsLeft > 0)
          Text(
            'Resend in 0:${_secondsLeft.toString().padLeft(2, '0')}',
            style: style,
          )
        else
          InkWell(
            onTap: onTap,
            child: Text(
              'Resend OTP',
              style: style.copyWith(
                color: actionColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}
