import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/features/auth/age_check_screen.dart';
import 'package:arangcada/features/auth/sign_up_gate.dart';
import 'package:arangcada/features/auth/terms_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

final _today = DateTime(2026, 12, 13);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required String initial,
  DateTime? birthDate,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final container = ProviderContainer();
  addTearDown(container.dispose);
  final router = GoRouter(
    initialLocation: initial,
    routes: [
      GoRoute(
        path: '/signup/age',
        builder: (_, _) => AgeCheckScreen(
          today: _today,
          pickBirthDate: (_, _) async => birthDate,
        ),
      ),
      GoRoute(path: '/signup/terms', builder: (_, _) => const TermsScreen()),
      GoRoute(
        path: '/signup',
        builder: (_, _) => const Scaffold(body: Text('registration form')),
      ),
      GoRoute(
        path: '/login',
        builder: (_, _) => const Scaffold(body: Text('login')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: AppTheme.current, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _chooseBirthDate(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('birth-date-button')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('continuing without a date of birth asks for one', (
    tester,
  ) async {
    await _pump(tester, initial: '/signup/age');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your date of birth to continue.'), findsOneWidget);
    expect(find.text('Before you sign up'), findsNothing);
  });

  testWidgets('an adult goes straight on to the Terms', (tester) async {
    final container = await _pump(
      tester,
      initial: '/signup/age',
      birthDate: DateTime(2000, 5, 1),
    );
    await _chooseBirthDate(tester);
    expect(find.byKey(const ValueKey('guardian-consent')), findsNothing);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Before you sign up'), findsOneWidget);
    final gate = container.read(signUpGateProvider);
    expect(gate.ageCleared, isTrue);
    expect(gate.guardianConsent, isFalse);
  });

  testWidgets('OK on the picker without choosing asks again, not refuses', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      initial: '/signup/age',
      birthDate: _today,
    );
    await _chooseBirthDate(tester);
    expect(
      find.text('Choose the year you were born, then the day.'),
      findsOneWidget,
    );
    expect(find.text('Continue'), findsOneWidget);
    expect(container.read(signUpGateProvider).ageRefused, isFalse);
  });

  testWidgets('the chosen date of birth shows its year', (tester) async {
    await _pump(
      tester,
      initial: '/signup/age',
      birthDate: DateTime(2000, 5, 1),
    );
    await _chooseBirthDate(tester);
    expect(find.textContaining('2000'), findsOneWidget);
  });

  testWidgets('someone under 15 cannot continue', (tester) async {
    final container = await _pump(
      tester,
      initial: '/signup/age',
      birthDate: DateTime(2012, 1, 1),
    );
    await _chooseBirthDate(tester);
    expect(
      find.text(
        'Sorry, you need to be at least 15 to create an ArangCada account.',
      ),
      findsOneWidget,
    );
    expect(find.text('Continue'), findsNothing);
    expect(container.read(signUpGateProvider).ageCleared, isFalse);
    await tester.tap(find.text('Back to Log In'));
    await tester.pumpAndSettle();
    expect(find.text('login'), findsOneWidget);
  });

  testWidgets('15 to 17 need a guardian’s consent first', (tester) async {
    final container = await _pump(
      tester,
      initial: '/signup/age',
      birthDate: DateTime(2010, 6, 1),
    );
    await _chooseBirthDate(tester);
    final consent = find.byKey(const ValueKey('guardian-consent'));
    expect(consent, findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Your parent or guardian needs to agree before you can sign up.',
      ),
      findsOneWidget,
    );
    expect(container.read(signUpGateProvider).ageCleared, isFalse);

    await tester.tap(consent);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Before you sign up'), findsOneWidget);
    expect(container.read(signUpGateProvider).guardianConsent, isTrue);
    final guardianAgreement = find.textContaining(
      'My parent or guardian and I have read',
    );
    // The agreement sits below the summary, past the first screenful.
    await tester.scrollUntilVisible(guardianAgreement, 200);
    expect(guardianAgreement, findsOneWidget);
  });

  testWidgets('the Terms must be agreed before the registration form', (
    tester,
  ) async {
    final container = await _pump(tester, initial: '/signup/terms');
    container
        .read(signUpGateProvider.notifier)
        .clearAge(guardianConsent: false);
    await tester.pumpAndSettle();

    final agree = find.text('Agree and Continue');
    await tester.scrollUntilVisible(agree, 200);
    await tester.tap(agree);
    await tester.pumpAndSettle();
    expect(
      find.text('You must agree to the Terms of Service and Privacy Policy.'),
      findsOneWidget,
    );
    expect(find.text('registration form'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('terms-agree')));
    await tester.pumpAndSettle();
    await tester.tap(agree);
    await tester.pumpAndSettle();
    expect(find.text('registration form'), findsOneWidget);
    expect(
      container.read(signUpGateProvider).acceptedTermsRevision,
      termsOfServiceRevision,
    );
  });
}
