import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../core/widgets/arang_ui.dart';
import '../../core/widgets/auth_footer.dart';
import 'sign_up_gate.dart';

typedef BirthDatePicker =
    Future<DateTime?> Function(BuildContext context, DateTime today);

Future<DateTime?> _showBirthDatePicker(BuildContext context, DateTime today) {
  return showDatePicker(
    context: context,
    // Opens on today, not on an adult birthday, so pressing OK without
    // choosing a date never passes the check. The screen treats today as
    // "no date chosen" rather than as a refusal.
    initialDate: today,
    firstDate: DateTime(today.year - 120),
    lastDate: today,
    initialDatePickerMode: DatePickerMode.year,
    helpText: 'Your date of birth',
    fieldLabelText: 'Date of birth',
  );
}

/// First screen of sign-up: the Terms of Service age rules (section 2).
///
/// The date of birth stays on this screen. Only the outcome (allowed, and
/// whether a guardian consented) is kept, in memory, for this sign-up.
class AgeCheckScreen extends ConsumerStatefulWidget {
  const AgeCheckScreen({this.today, this.pickBirthDate, super.key});

  /// Overridable for tests; defaults to the device's current date.
  final DateTime? today;

  /// Overridable for tests; defaults to the Material date picker.
  final BirthDatePicker? pickBirthDate;

  @override
  ConsumerState<AgeCheckScreen> createState() => _AgeCheckScreenState();
}

class _AgeCheckScreenState extends ConsumerState<AgeCheckScreen> {
  DateTime? _birthDate;
  bool _guardianConsent = false;
  String? _error;

  DateTime get _today {
    final now = widget.today ?? DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  AgeEligibility? get _eligibility =>
      _birthDate == null ? null : eligibilityForAge(ageOn(_birthDate!, _today));

  Future<void> _pick() async {
    // A refusal on this device stands until the app restarts, so picking
    // another date straight after does not undo it.
    if (ref.read(signUpGateProvider).ageRefused) return;
    final picker = widget.pickBirthDate ?? _showBirthDatePicker;
    final picked = await picker(context, _today);
    if (!mounted || picked == null) return;
    // Today is where the picker opens, so it means OK was pressed without
    // choosing; nobody signing up was born today. Ask again instead of
    // refusing, which would lock this device out until a restart.
    if (DateUtils.isSameDay(picked, _today)) {
      setState(() => _error = 'Choose the year you were born, then the day.');
      return;
    }
    setState(() {
      _birthDate = DateTime(picked.year, picked.month, picked.day);
      _guardianConsent = false;
      _error = null;
    });
    if (_eligibility == AgeEligibility.tooYoung) {
      ref.read(signUpGateProvider.notifier).blockAge();
    }
  }

  void _continue() {
    final eligibility = _eligibility;
    if (eligibility == null) {
      setState(() => _error = 'Enter your date of birth to continue.');
      return;
    }
    if (eligibility == AgeEligibility.tooYoung) return;
    if (ref.read(signUpGateProvider).ageRefused) return;
    if (eligibility == AgeEligibility.needsGuardianConsent &&
        !_guardianConsent) {
      setState(
        () => _error =
            'Your parent or guardian needs to agree before you can sign up.',
      );
      return;
    }
    ref
        .read(signUpGateProvider.notifier)
        .clearAge(
          guardianConsent: eligibility == AgeEligibility.needsGuardianConsent,
        );
    context.push('/signup/terms');
  }

  String _formatDate(DateTime date) =>
      MaterialLocalizations.of(context).formatFullDate(date);

  @override
  Widget build(BuildContext context) {
    final refused = ref.watch(signUpGateProvider).ageRefused;
    final eligibility = refused ? AgeEligibility.tooYoung : _eligibility;
    return Scaffold(
      appBar: AppBar(title: const Text('Sign up')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.xl),
              children: [
                const Text('How old are you?', style: AppTypography.display),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'We need your date of birth before you create an account.',
                  style: AppTypography.bodySm.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                const Text('Date of birth', style: AppTypography.label),
                const SizedBox(height: AppSpacing.xs),
                OutlinedButton.icon(
                  key: const ValueKey('birth-date-button'),
                  onPressed: _pick,
                  icon: const Icon(Icons.cake_outlined),
                  label: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _birthDate == null
                          ? 'Choose your date of birth'
                          : _formatDate(_birthDate!),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'We only use this to check your age. It isn’t saved.',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
                if (eligibility == AgeEligibility.tooYoung) ...[
                  const SizedBox(height: AppSpacing.lg),
                  const _Notice(
                    color: AppColors.dangerFill,
                    textColor: AppColors.dangerDeep,
                    text:
                        'Sorry, you need to be at least $minimumSignUpAge to '
                        'create an ArangCada account.',
                  ),
                ],
                if (eligibility == AgeEligibility.needsGuardianConsent) ...[
                  const SizedBox(height: AppSpacing.lg),
                  const _Notice(
                    color: AppColors.amberFill,
                    textColor: AppColors.amberText,
                    text:
                        'Because you are under $ageOfMajority, a parent or '
                        'legal guardian must agree to the Terms of Service '
                        'and supervise your use of the app.',
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  InkWell(
                    onTap: () => setState(() {
                      _guardianConsent = !_guardianConsent;
                      _error = null;
                    }),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    child: Row(
                      children: [
                        Checkbox(
                          key: const ValueKey('guardian-consent'),
                          value: _guardianConsent,
                          visualDensity: VisualDensity.compact,
                          onChanged: (value) => setState(() {
                            _guardianConsent = value ?? false;
                            _error = null;
                          }),
                        ),
                        const SizedBox(width: AppSpacing.xxs),
                        const Expanded(
                          child: Text(
                            'My parent or guardian has agreed and will '
                            'supervise my use of ArangCada.',
                            style: AppTypography.bodySm,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    _error!,
                    style: AppTypography.bodySm.copyWith(
                      color: AppColors.danger,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xl),
                if (eligibility == AgeEligibility.tooYoung)
                  ArangButton(
                    label: 'Back to Log In',
                    onPressed: () => context.go('/login'),
                  )
                else
                  ArangButton(
                    label: 'Continue',
                    icon: Icons.arrow_forward,
                    iconTrailing: true,
                    onPressed: _continue,
                  ),
                const SizedBox(height: AppSpacing.md),
                AuthSwitchLink(
                  question: 'Already have an account?',
                  actionLabel: 'Log In',
                  onTap: () => context.go('/login'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.color,
    required this.textColor,
    required this.text,
  });

  final Color color;
  final Color textColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
      child: Text(text, style: AppTypography.bodySm.copyWith(color: textColor)),
    );
  }
}
