import 'dart:typed_data';

import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/auth_repository.dart';
import 'package:arangcada/data/repositories/sign_in_attempts.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/features/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _Auth extends Fake implements AuthRepository {
  _Auth(this.failure);
  DemoAuthException failure;
  int calls = 0;
  @override
  Future<DemoUser> signIn({
    required String email,
    required String password,
  }) async {
    calls++;
    throw failure;
  }
}

void main() {
  // In memory: a write to a real file never finishes inside a widget test, and
  // closing the box then waits for it for ever.
  late Box<String> box;
  setUp(() async {
    box = await Hive.openBox<String>('login', bytes: Uint8List(0));
  });
  tearDown(() => box.close());

  Future<void> tryOnce(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).at(1), 'wrong');
    await tester.ensureVisible(find.text('Log In'));
    await tester.tap(find.text('Log In'));
    await tester.pump();
    await tester.pump();
  }

  Future<_Auth> open(WidgetTester tester, DemoAuthException failure) async {
    final auth = _Auth(failure);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          signInAttemptsProvider.overrideWithValue(SignInAttempts(box)),
        ],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.enterText(find.byType(TextField).at(0), 'a@example.test');
    return auth;
  }

  testWidgets(
    'the fifth wrong password shuts the button and says for how long',
    (tester) async {
      final auth = await open(
        tester,
        const WrongPasswordException('Unable to sign in.'),
      );
      for (var i = 0; i < 3; i++) {
        await tryOnce(tester);
      }
      expect(find.textContaining('2 tries left'), findsOneWidget);
      await tryOnce(tester);
      await tryOnce(tester);
      expect(find.textContaining('All 5 tries are used'), findsOneWidget);
      expect(find.textContaining('Try again in 1'), findsOneWidget);
      expect(find.text('Forgot password?'), findsOneWidget);
      expect(auth.calls, 5);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a dropped connection does not use up a try', (tester) async {
    await open(tester, const DemoAuthException('No connection.'));
    for (var i = 0; i < 6; i++) {
      await tryOnce(tester);
    }
    expect(find.text('Log In'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
