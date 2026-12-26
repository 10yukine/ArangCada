import 'package:arangcada/app/router.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/auth_repository.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/features/auth/sign_up_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Auth extends Fake implements AuthRepository {
  @override
  DemoUser? get currentUser => null;
}

class _App extends ConsumerWidget {
  const _App();
  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    theme: AppTheme.current,
    routerConfig: ref.watch(appRouterProvider),
  );
}

void main() {
  testWidgets('a signed-out visitor reaches registration only through the '
      'age check and the Terms', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = DemoState();
    final container = ProviderContainer(
      overrides: [
        demoStateProvider.overrideWithValue(state),
        authRepositoryProvider.overrideWithValue(_Auth()),
        sessionRestorationProvider.overrideWith((ref) async {}),
      ],
    );
    addTearDown(() {
      container.dispose();
      state.dispose();
    });
    final router = container.read(appRouterProvider);
    String path() => router.routeInformationProvider.value.uri.path;
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const _App()),
    );
    await settle();
    expect(path(), '/login');

    router.go('/signup');
    await settle();
    expect(path(), '/signup/age');

    router.go('/signup/terms');
    await settle();
    expect(path(), '/signup/age');

    container
        .read(signUpGateProvider.notifier)
        .clearAge(guardianConsent: false);
    router.go('/signup');
    await settle();
    expect(path(), '/signup/terms');

    container.read(signUpGateProvider.notifier).acceptTerms();
    router.go('/signup');
    await settle();
    expect(path(), '/signup');
    // A signed-in account never sees the sign-up screens.
    state.setCurrentUser(
      const DemoUser(
        email: 'juan@example.test',
        displayName: 'Juan Dela Cruz',
        role: DemoRole.commuter,
        mobileNumber: '+639171234567',
        phoneVerified: true,
      ),
    );
    await settle();
    for (final signUpPath in ['/signup/age', '/signup/terms', '/signup']) {
      router.go(signUpPath);
      await settle();
      expect(path(), '/home');
    }
  });
}
