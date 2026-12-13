import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Eligibility and consent a visitor must clear before the registration form.
///
/// The rules mirror section 2 of the Terms of Service
/// (apps/web/legal/TERMS_OF_SERVICE.md): commuters must be 18 or older;
/// 15 to 17 may register only with a parent or legal guardian's consent and
/// supervision; under 15 may not create an account.
///
/// This is a client-side gate, like the phone-verification redirect. The
/// date of birth is used only to work out the age on this device and is never
/// stored or sent. Nothing here authorizes an operation on the server.
const int minimumSignUpAge = 15;
const int ageOfMajority = 18;

/// The Terms of Service revision the in-app summary describes. Bump this when
/// the published Terms change, so the summary is reviewed at the same time.
const String termsOfServiceRevision = 'November 2026';

enum AgeEligibility { tooYoung, needsGuardianConsent, adult }

/// Whole years between [birthDate] and [today], counting a birthday as
/// reached on the day itself. A 29 February birthday is reached on 1 March in
/// non-leap years.
int ageOn(DateTime birthDate, DateTime today) {
  var age = today.year - birthDate.year;
  final hadBirthdayThisYear =
      today.month > birthDate.month ||
      (today.month == birthDate.month && today.day >= birthDate.day);
  if (!hadBirthdayThisYear) age--;
  return age;
}

AgeEligibility eligibilityForAge(int age) {
  if (age < minimumSignUpAge) return AgeEligibility.tooYoung;
  if (age < ageOfMajority) return AgeEligibility.needsGuardianConsent;
  return AgeEligibility.adult;
}

class SignUpGateState {
  const SignUpGateState({
    this.ageRefused = false,
    this.ageCleared = false,
    this.guardianConsent = false,
    this.acceptedTermsRevision,
  });

  /// The visitor gave a date of birth under [minimumSignUpAge]. Kept until
  /// the app restarts so another date picked straight after can't undo it.
  final bool ageRefused;

  /// The visitor gave a date of birth that allows registration, and, for 15
  /// to 17, confirmed a parent or guardian's consent.
  final bool ageCleared;

  /// True only when the visitor is 15 to 17 and confirmed guardian consent.
  final bool guardianConsent;

  /// The Terms revision the visitor agreed to on the terms screen, if any.
  final String? acceptedTermsRevision;

  bool get termsAccepted => acceptedTermsRevision == termsOfServiceRevision;

  /// Whether the registration form may be shown.
  bool get cleared => ageCleared && termsAccepted;
}

class SignUpGate extends Notifier<SignUpGateState> {
  @override
  SignUpGateState build() => const SignUpGateState();

  /// A new age answer always sends the visitor back through the Terms, whose
  /// wording differs when a guardian is agreeing too.
  void clearAge({required bool guardianConsent}) {
    if (state.ageRefused) return;
    state = SignUpGateState(
      ageCleared: true,
      guardianConsent: guardianConsent,
    );
  }

  /// Called when a date of birth fails the check. An earlier pass does not
  /// carry over, and the refusal stands until the app restarts.
  void blockAge() => state = const SignUpGateState(ageRefused: true);

  void acceptTerms() {
    state = SignUpGateState(
      ageCleared: state.ageCleared,
      guardianConsent: state.guardianConsent,
      acceptedTermsRevision: termsOfServiceRevision,
    );
  }

  /// Called once an account has been created, so the next sign-up on this
  /// device starts from the age check again. A refusal is kept.
  void reset() => state = SignUpGateState(ageRefused: state.ageRefused);
}

final signUpGateProvider = NotifierProvider<SignUpGate, SignUpGateState>(
  SignUpGate.new,
);

/// Where a signed-out visitor heading for [path] must go first, or null when
/// they may continue. Only the sign-up paths are gated.
String? signUpGateRedirect(String path, SignUpGateState gate) {
  if (path == '/signup/terms' && !gate.ageCleared) return '/signup/age';
  if (path == '/signup') {
    if (!gate.ageCleared) return '/signup/age';
    if (!gate.termsAccepted) return '/signup/terms';
  }
  return null;
}
