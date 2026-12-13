import 'package:arangcada/features/auth/sign_up_gate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ageOn', () {
    test('counts a birthday as reached on the day itself', () {
      final today = DateTime(2026, 12, 13);
      expect(ageOn(DateTime(2008, 12, 13), today), 18);
      expect(ageOn(DateTime(2008, 12, 14), today), 17);
      expect(ageOn(DateTime(2011, 12, 13), today), 15);
      expect(ageOn(DateTime(2011, 12, 14), today), 14);
    });

    test('a 29 February birthday is reached on 1 March in a common year', () {
      expect(ageOn(DateTime(2008, 2, 29), DateTime(2026, 2, 28)), 17);
      expect(ageOn(DateTime(2008, 2, 29), DateTime(2026, 3, 1)), 18);
    });
  });

  test('eligibility follows Terms of Service section 2', () {
    expect(eligibilityForAge(14), AgeEligibility.tooYoung);
    expect(eligibilityForAge(15), AgeEligibility.needsGuardianConsent);
    expect(eligibilityForAge(17), AgeEligibility.needsGuardianConsent);
    expect(eligibilityForAge(18), AgeEligibility.adult);
  });

  test('registration waits for the age check and then the Terms', () {
    const none = SignUpGateState();
    expect(signUpGateRedirect('/signup', none), '/signup/age');
    expect(signUpGateRedirect('/signup/terms', none), '/signup/age');
    expect(signUpGateRedirect('/signup/age', none), isNull);
    expect(signUpGateRedirect('/login', none), isNull);

    const aged = SignUpGateState(ageCleared: true);
    expect(signUpGateRedirect('/signup/terms', aged), isNull);
    expect(signUpGateRedirect('/signup', aged), '/signup/terms');

    const done = SignUpGateState(
      ageCleared: true,
      acceptedTermsRevision: termsOfServiceRevision,
    );
    expect(signUpGateRedirect('/signup', done), isNull);

    const oldTerms = SignUpGateState(
      ageCleared: true,
      acceptedTermsRevision: 'an older revision',
    );
    expect(signUpGateRedirect('/signup', oldTerms), '/signup/terms');
  });

  test('a failed age check clears an earlier pass', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final gate = container.read(signUpGateProvider.notifier);
    gate.clearAge(guardianConsent: false);
    gate.acceptTerms();
    expect(container.read(signUpGateProvider).cleared, isTrue);
    gate.blockAge();
    expect(container.read(signUpGateProvider).cleared, isFalse);
    expect(container.read(signUpGateProvider).termsAccepted, isFalse);

    // The refusal stands: a later pass is ignored, and reset keeps it.
    gate.clearAge(guardianConsent: false);
    expect(container.read(signUpGateProvider).ageCleared, isFalse);
    gate.reset();
    expect(container.read(signUpGateProvider).ageRefused, isTrue);
  });

  test('a new age answer sends the visitor back through the Terms', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final gate = container.read(signUpGateProvider.notifier);
    gate.clearAge(guardianConsent: false);
    gate.acceptTerms();
    gate.clearAge(guardianConsent: true);
    final state = container.read(signUpGateProvider);
    expect(state.guardianConsent, isTrue);
    expect(state.termsAccepted, isFalse);
  });
}
