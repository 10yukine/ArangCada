import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pinput/pinput.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../core/format/ph_mobile.dart';
import '../../core/widgets/arang_ui.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/repositories/auth_repository.dart';

/// Holds an account until a 6-digit SMS code proves the account holder
/// controls the mobile number they typed.
///
/// Decided with Calamba City Hall context on 31 Aug 2026: a Filipino holds one
/// or two SIMs but can create unlimited email addresses, so the SIM is the
/// stronger anti-fraud anchor. Gating on it raises the cost of a fake booking.
///
/// This screen is a **convenience gate**. The real enforcement is server-side:
/// `request_ride`, `can_driver_go_online` and `create_ride_share_link` each
/// refuse an unverified account, so a tampered client that skips this screen
/// still cannot book, drive, or share a link.
///
/// Used for registration and accounts asked to confirm their number again.
/// A later change to an already-verified number is
/// confirmed inline on the Account & Security screen instead of here -- see
/// `edit_profile_screen.dart` -- because the owner decided that flow should
/// not have its own page at all (5 Sep 2026).
class VerifyPhoneScreen extends ConsumerStatefulWidget {
  const VerifyPhoneScreen({this.initialError, super.key});

  /// Why the code that sign-up tried to send never went out.
  ///
  /// Registration deliberately treats a failed send as non-fatal -- the account
  /// already exists, so bouncing back to the form would orphan it -- but it
  /// then set the message on a screen it immediately navigated away from, so
  /// the reason was destroyed on the way here. The user landed on a screen
  /// saying "We sent it by SMS" when nothing had been sent, and the only clue
  /// was a 60-second wait for a Resend button.
  final String? initialError;

  @override
  ConsumerState<VerifyPhoneScreen> createState() => _VerifyPhoneScreenState();
}

/// The server's resend schedule for a number (see record_otp_send and
/// otp_resend_status): seconds until another code may be sent, and how many
/// of the four codes per hour are left. Null when it cannot be read (demo
/// accounts, no connection); the screen then keeps its own count.
typedef OtpResendStatus = ({int waitSeconds, int sendsLeft});

final otpResendStatusProvider =
    Provider<Future<OtpResendStatus?> Function(String)>(
      (ref) => (phone) async {
        try {
          final result = await Supabase.instance.client.rpc(
            'otp_resend_status',
            params: {'p_phone': phone},
          );
          if (result is! Map) return null;
          return (
            waitSeconds: (result['wait_seconds'] as num).toInt(),
            sendsLeft: (result['sends_left'] as num).toInt(),
          );
        } catch (_) {
          return null;
        }
      },
    );

class _VerifyPhoneScreenState extends ConsumerState<VerifyPhoneScreen>
    with SingleTickerProviderStateMixin {
  static const _codeLength = 6;

  /// Mirrors the server schedule (60 s before the first resend, 120 s before
  /// each later one, four codes an hour) until the server's own numbers
  /// arrive. The countdown is a courtesy; the server is the throttle.
  static const _firstCooldown = 60;
  static const _laterCooldown = 120;
  static const _codesPerHour = 4;
  int _codesSent = 1;
  int _sendsLeft = _codesPerHour - 1;

  /// True when the server says no code has gone to this number in the last
  /// hour. Sign-up sends one on the way here, but an account asked to confirm
  /// its number again (20261006090000) arrives without one. The screen then
  /// offers to send it, and does not say one was sent.
  bool _noCodeYet = false;

  final _pinController = TextEditingController();
  final _pinFocus = FocusNode();

  bool _busy = false;
  String? _error;
  String? _notice;
  int _secondsLeft = 0;
  Timer? _cooldownTimer;

  /// A wrong code already turns the cells red and prints a message. The shake
  /// is the third channel, not the only one -- motion must never be the sole
  /// carrier of a state change, because it is over before a distracted user
  /// looks back at the screen.
  late final AnimationController _shake;

  /// Set the instant a code is accepted, so the checkmark can play while the
  /// router redirect resolves. Without it the screen sits on 'Checking...'
  /// and the one moment worth confirming passes invisibly.
  bool _verified = false;

  @override
  void initState() {
    super.initState();
    _error = widget.initialError;
    _shake = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    // Pinput drives the controller, but nothing else rebuilds this screen when
    // the text changes, so the Verify button stayed disabled even on six
    // typed digits until some unrelated setState happened to fire.
    _pinController.addListener(_onPinChanged);
    // The code was already sent by the sign-up flow, so the cooldown starts
    // immediately rather than after the first resend. Otherwise the user sees
    // an enabled Resend button that the server will reject.
    _startCooldown();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _shake.dispose();
    _pinController.removeListener(_onPinChanged);
    _pinController.dispose();
    _pinFocus.dispose();
    super.dispose();
  }

  void _onPinChanged() {
    if (mounted) setState(() {});
  }

  void _startCooldown() {
    final local = _codesSent <= 1 ? _firstCooldown : _laterCooldown;
    _runCountdown(local);
    unawaited(_syncWithServer());
  }

  /// Replaces the local guess with the server's schedule when it can be read,
  /// so reopening this screen or a code sent elsewhere shows the real wait.
  Future<void> _syncWithServer() async {
    final phone = _phone;
    if (phone == null) return;
    final status = await ref.read(otpResendStatusProvider)(phone);
    if (!mounted || status == null) return;
    _sendsLeft = status.sendsLeft;
    _noCodeYet = _codesSent <= 1 && status.sendsLeft >= _codesPerHour;
    _runCountdown(status.waitSeconds);
  }

  void _runCountdown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() => _secondsLeft = seconds);
    if (seconds <= 0) return;
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _secondsLeft -= 1);
      if (_secondsLeft <= 0) timer.cancel();
    });
  }

  String? get _phone => ref.read(demoStateProvider).currentUser?.mobileNumber;

  Future<void> _submit(String code) async {
    final phone = _phone;
    if (phone == null || _busy) return;

    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });

    try {
      await ref
          .read(authRepositoryProvider)
          .verifyPhoneOtp(e164Phone: phone, token: code);
      // No navigation here. The router redirect watches DemoState and moves the
      // user to their role home once needsPhoneVerification flips false.
      // Navigating manually as well would race the redirect.
      if (mounted) setState(() => _verified = true);
    } on DemoAuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        // Clear the field so the user retypes rather than editing six wrong
        // digits one at a time.
        _pinController.clear();
      });
      unawaited(HapticFeedback.mediumImpact());
      _shake.forward(from: 0);
      _pinFocus.requestFocus();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    final phone = _phone;
    if (phone == null || _busy || _secondsLeft > 0) return;

    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });

    try {
      await ref.read(authRepositoryProvider).sendPhoneOtp(phone);
      if (!mounted) return;
      _codesSent += 1;
      _sendsLeft = math.max(0, _sendsLeft - 1);
      final first = _noCodeYet;
      _noCodeYet = false;
      setState(
        () => _notice = first
            ? 'Your code is on its way.'
            : 'A new code is on its way.',
      );
      _startCooldown();
    } on DemoAuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Opens the phone-setup screen so a mistyped number can be corrected
  /// without deleting the account and retyping every sign-up field.
  void _changeNumber() {
    if (_busy) return;
    context.go('/complete-mobile-profile');
  }

  /// Abandons a new registration and returns to the sign-up form. After an
  /// app restart the router sends this to the age check first, because the
  /// sign-up gate (sign_up_gate.dart) lives in memory only.
  ///
  /// Signing out first is not optional today: this screen is only reachable
  /// once the account exists and is signed in, so without ending the session
  /// the router's verification gate redirects straight back here. `/signup` is
  /// an auth path, so a signed-out user is allowed to land on it. Never shown
  /// to a website admin: that account is not a registration to abandon.
  Future<void> _cancelSignUp() async {
    if (_busy) return;
    setState(() => _busy = true);

    final auth = ref.read(authRepositoryProvider);
    try {
      // Delete first, sign out second. Deleting needs the session that names
      // the account, so signing out first would leave the row behind with no
      // way for this device to reach it again.
      await auth.abandonUnverifiedRegistration();
    } on Exception {
      // Deliberately swallowed. If the delete fails -- offline, or the account
      // turned out to be verified after all -- the user must still be able to
      // leave this screen. A stranded user is worse than a stray row, and the
      // hourly sweep collects the row anyway.
    }

    try {
      await auth.signOut();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        context.go('/signup');
      }
    }
  }

  Future<void> _signOut() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).signOut();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        context.go('/login');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = _phone;
    // In full, not masked: this is the moment a typo has to be spotted, and
    // the number is the user's own, on their own screen.
    // Non-breaking spaces keep the number on one line at narrow widths.
    final shown = phone == null
        ? 'your mobile number'
        : normalizePhMobile(phone).display.replaceAll(' ', '\u00A0');
    final account = ref.watch(demoStateProvider).currentUser;
    final isAdmin = account?.isAdminAccount == true;
    final isReconfirming =
        !isAdmin && account?.phoneReverificationRequired == true;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    // The pin row is the one thing on this screen that cannot wrap. Six fixed
    // 48 px cells plus their separators overflow a 320 dp handset once the
    // screen margins are taken out, and a fixed 56 px height clips the digit
    // at the app's 1.3x text-scale ceiling. Both follow what is available.
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final cellHeight = (56.0 * textScale).clamp(56.0, 76.0);

    return Scaffold(
      backgroundColor: AppColors.screenBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              children: [
                // Registration's fourth and final step: the bar continues
                // from where the sign-up form left it and fills on arrival.
                if (!isAdmin && !isReconfirming)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.xl,
                      AppSpacing.lg,
                      AppSpacing.xl,
                      0,
                    ),
                    child: Semantics(
                      label: 'Step 4 of 4',
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0.75, end: 1),
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 420),
                        curve: Curves.easeOutCubic,
                        builder: (context, value, _) => ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: value,
                            minHeight: 8,
                            color: AppColors.primary,
                            backgroundColor: AppColors.primaryFill,
                          ),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.xl,
                      AppSpacing.xl,
                      AppSpacing.xl,
                      AppSpacing.md,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          isAdmin || isReconfirming
                              ? 'Verify your number'
                              : 'Step 4 of 4',
                          style: AppTypography.label.copyWith(
                            color: AppColors.primary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        const Text(
                          'Enter your code',
                          style: AppTypography.display,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        if (isReconfirming) ...[
                          Text(
                            'We now send codes by text message. Confirm your '
                            'number once more to keep using ArangCada.',
                            style: AppTypography.bodySm.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                        ],
                        Text(
                          // Codes go by text message since 13 Oct 2026.
                          _noCodeYet
                              ? 'Tap Send code and we will text a 6-digit '
                                    'code to $shown.'
                              : 'We sent a 6-digit code to $shown by text '
                                    'message.',
                          style: AppTypography.bodySm.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: _busy || _verified
                                ? null
                                : _changeNumber,
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 40),
                            ),
                            child: const Text('Wrong number? Change number'),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            const gap = AppSpacing.xs;
                            final cellWidth =
                                ((constraints.maxWidth -
                                            gap * (_codeLength - 1)) /
                                        _codeLength)
                                    .clamp(38.0, 52.0);
                            final defaultPinTheme = PinTheme(
                              width: cellWidth,
                              height: cellHeight,
                              textStyle: AppTypography.h2.copyWith(
                                color: AppColors.ink,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.inputFill,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.input,
                                ),
                                border: Border.all(color: AppColors.border),
                              ),
                            );

                            return AnimatedBuilder(
                              animation: _shake,
                              builder: (context, child) {
                                // Damped sine: three passes that decay to
                                // nothing, so the row settles.
                                final t = _shake.value;
                                final dx =
                                    math.sin(t * math.pi * 3) * 8 * (1 - t);
                                return Transform.translate(
                                  offset: Offset(dx, 0),
                                  child: child,
                                );
                              },
                              child: Pinput(
                                length: _codeLength,
                                controller: _pinController,
                                focusNode: _pinFocus,
                                autofocus: true,
                                enabled: !_busy && !_verified,
                                defaultPinTheme: defaultPinTheme,
                                separatorBuilder: (index) =>
                                    const SizedBox(width: gap),
                                focusedPinTheme: defaultPinTheme.copyWith(
                                  decoration: defaultPinTheme.decoration!
                                      .copyWith(
                                        border: Border.all(
                                          color: AppColors.primary,
                                          width: 2,
                                        ),
                                      ),
                                ),
                                errorPinTheme: defaultPinTheme.copyWith(
                                  decoration: defaultPinTheme.decoration!
                                      .copyWith(
                                        color: AppColors.dangerFill,
                                        border: Border.all(
                                          color: AppColors.dangerBorder,
                                        ),
                                      ),
                                ),
                                forceErrorState: _error != null,
                                keyboardType: TextInputType.number,
                                // Pinput's default autofillHints include
                                // oneTimeCode (Android's SMS OTP hint), so the
                                // keyboard offers the code from the
                                // notification without an extra dependency or
                                // the app reading the clipboard.
                                onCompleted: _submit,
                              ),
                            );
                          },
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            _error!,
                            style: AppTypography.bodySm.copyWith(
                              color: AppColors.danger,
                            ),
                          ),
                        ],
                        if (_notice != null) ...[
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            _notice!,
                            style: AppTypography.bodySm.copyWith(
                              color: AppColors.green,
                            ),
                          ),
                        ],
                        const SizedBox(height: AppSpacing.md),
                        // A countdown is not a control: while it runs it is
                        // plain text, and the button only exists once the
                        // server would accept the resend.
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: AppSpacing.xxs,
                          children: [
                            if (!_noCodeYet)
                              Text(
                                "Didn't get it?",
                                style: AppTypography.bodySm.copyWith(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            if (_secondsLeft > 0)
                              Text(
                                _sendsLeft == 0
                                    ? 'No more codes for now. Try again in '
                                          '${(_secondsLeft / 60).ceil()} min'
                                    : 'Resend code in '
                                          '${_secondsLeft ~/ 60}:'
                                          '${(_secondsLeft % 60).toString().padLeft(2, '0')}',
                                style: AppTypography.bodySm.copyWith(
                                  color: AppColors.textMuted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              )
                            else
                              TextButton(
                                onPressed: _busy || _verified ? null : _resend,
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 40),
                                ),
                                child: Text(
                                  _noCodeYet ? 'Send code' : 'Resend code',
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                // Bottom-pinned like the sign-up steps, so the action sits in
                // the same place and rides above the keyboard.
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xl,
                    AppSpacing.xs,
                    AppSpacing.xl,
                    AppSpacing.xs,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ArangButton(
                        label: _busy || _verified ? 'Checking...' : 'Verify',
                        onPressed:
                            _busy ||
                                _verified ||
                                _pinController.text.length < _codeLength
                            ? null
                            : () => _submit(_pinController.text),
                      ),
                      // Hidden while typing the code, so it cannot crowd the
                      // cells or be hit by accident.
                      if (!isAdmin &&
                          MediaQuery.viewInsetsOf(context).bottom == 0)
                        TextButton(
                          onPressed: _busy || _verified
                              ? null
                              : isReconfirming
                              ? _signOut
                              : _cancelSignUp,
                          child: Text(
                            isReconfirming ? 'Sign out' : 'Cancel sign-up',
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
