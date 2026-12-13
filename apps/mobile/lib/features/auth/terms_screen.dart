import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../core/widgets/arang_ui.dart';
import '../../core/widgets/auth_footer.dart';
import 'sign_up_gate.dart';

/// Second screen of sign-up: the main points of the Terms of Service, with
/// links to the full Terms and Privacy Policy, and an explicit agreement.
///
/// The points summarize apps/web/legal/TERMS_OF_SERVICE.md (its TL;DR and
/// section 2). When the Terms change, update these points and
/// [termsOfServiceRevision] together.
class TermsScreen extends ConsumerStatefulWidget {
  const TermsScreen({super.key});

  @override
  ConsumerState<TermsScreen> createState() => _TermsScreenState();
}

class _TermsScreenState extends ConsumerState<TermsScreen> {
  bool _agreed = false;
  String? _error;

  static const _points = <(IconData, String)>[
    (
      Icons.school_outlined,
      'ArangCada is an academic capstone pilot in internal testing. It is not '
          'a commercial service and has no guaranteed uptime.',
    ),
    (
      Icons.place_outlined,
      'Rides are tricycle trips within Calamba City only.',
    ),
    (
      Icons.payments_outlined,
      'The server sets your fare from the Calamba City fare ordinance, using '
          'straight-line distance. During the pilot test it adds a driver '
          'supplement and a system fee, shown before you book. There is no '
          'surge pricing. Rides are paid in cash.',
    ),
    (
      Icons.sos_outlined,
      'The SOS button alerts ArangCada administrators. It does not replace '
          'calling local emergency services.',
    ),
    (
      Icons.verified_user_outlined,
      'Riders must be 18 or older. Riders aged 15 to 17 need a parent or '
          'guardian’s consent and supervision.',
    ),
  ];

  void _continue() {
    if (!_agreed) {
      setState(
        () => _error =
            'You must agree to the Terms of Service and Privacy Policy.',
      );
      return;
    }
    ref.read(signUpGateProvider.notifier).acceptTerms();
    context.push('/signup');
  }

  @override
  Widget build(BuildContext context) {
    final guardian = ref.watch(signUpGateProvider).guardianConsent;
    return Scaffold(
      appBar: AppBar(title: const Text('Terms of Service')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.xl),
              children: [
                const Text('Before you sign up', style: AppTypography.display),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Here are the main points of our Terms of Service '
                  '($termsOfServiceRevision). Please read the full Terms and '
                  'Privacy Policy too.',
                  style: AppTypography.bodySm.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                for (final (icon, text) in _points) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, size: 22, color: AppColors.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: Text(text, style: AppTypography.body)),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                const AuthLegalNotice(
                  prefixText: 'Read the full ',
                  textAlign: TextAlign.start,
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(height: AppSpacing.lg),
                InkWell(
                  onTap: () => setState(() {
                    _agreed = !_agreed;
                    _error = null;
                  }),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  child: Row(
                    children: [
                      Checkbox(
                        key: const ValueKey('terms-agree'),
                        value: _agreed,
                        visualDensity: VisualDensity.compact,
                        onChanged: (value) => setState(() {
                          _agreed = value ?? false;
                          _error = null;
                        }),
                      ),
                      const SizedBox(width: AppSpacing.xxs),
                      Expanded(
                        child: Text(
                          guardian
                              ? 'My parent or guardian and I have read and '
                                    'agree to the Terms of Service and '
                                    'Privacy Policy.'
                              : 'I have read and agree to the Terms of '
                                    'Service and Privacy Policy.',
                          style: AppTypography.bodySm,
                        ),
                      ),
                    ],
                  ),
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
                const SizedBox(height: AppSpacing.xl),
                ArangButton(
                  label: 'Agree and Continue',
                  icon: Icons.arrow_forward,
                  iconTrailing: true,
                  onPressed: _continue,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
