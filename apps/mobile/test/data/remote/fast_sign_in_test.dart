import 'dart:async';
import 'dart:convert';

import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/remote/supabase_auth_repository.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late DemoState state;
  late Completer<void> extras;
  late List<String> requests;
  late SupabaseAuthRepository repository;

  http.Response json(http.Request request, Object? body, [int status = 200]) =>
      http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );

  final slowProfile = Completer<void>();
  void build({
    required String role,
    String fareClass = 'regular',
    bool stall = false,
  }) {
    state = DemoState();
    addTearDown(state.dispose);
    extras = Completer<void>();
    requests = [];
    repository = SupabaseAuthRepository(
      SupabaseClient(
        'https://example.test',
        'synthetic',
        authOptions: const AuthClientOptions(
          autoRefreshToken: false,
          authFlowType: AuthFlowType.implicit,
        ),
        httpClient: MockClient((request) async {
          final path = request.url.path;
          requests.add(path);
          if (path.endsWith('/token')) {
            return json(request, {
              'access_token': 'test-token',
              'refresh_token': 'test-refresh',
              'expires_in': 3600,
              'token_type': 'bearer',
              'user': {
                'id': 'user-1',
                'email': 'driver@example.test',
                'aud': 'authenticated',
                'created_at': '2026-09-01T00:00:00Z',
                'user_metadata': <String, dynamic>{},
                'app_metadata': <String, dynamic>{},
              },
            });
          }
          if (path.endsWith('/profiles')) {
            if (stall) await slowProfile.future;
            return json(request, {
              'role': role,
              'display_name': 'Test Person',
              'is_internal_tester': false,
              'phone_verified_at': '2026-09-01T00:00:00Z',
              'avatar_path': 'user-1/photo.jpg',
              'fare_class': fareClass,
            });
          }
          await extras.future;
          if (path.contains('/object/sign/')) {
            return json(request, {'signedURL': '/object/sign/photo?token=t'});
          }
          if (path.endsWith('/driver_profiles')) {
            return json(request, {
              'toda_zones': {'name': 'Demo TODA'},
            });
          }
          return json(request, {'message': 'claims are down'}, 500);
        }),
      ),
      state,
    );
  }

  test('a driver is signed in before the photo and TODA name arrive', () async {
    build(role: 'driver');
    final user = await repository
        .signIn(email: 'driver@example.test', password: 'synthetic')
        .timeout(const Duration(seconds: 2));
    expect(user.role, DemoRole.driver);
    expect(state.currentUser?.avatarUrl, isNull);
    expect(state.driverTodaName, isNull);
    extras.complete();
    await pumpEventQueue(times: 50);
    expect(state.currentUser?.avatarUrl, contains('photo'));
    expect(state.driverTodaName, 'Demo TODA');
  });

  test('a discount is priced at once and a failed label keeps it', () async {
    build(role: 'commuter', fareClass: 'discounted');
    await repository.signIn(
      email: 'driver@example.test',
      password: 'synthetic',
    );
    expect(state.userFareClass, UserFareClass.student);
    extras.complete();
    await pumpEventQueue(times: 50);
    expect(state.currentUser, isNotNull);
    expect(state.userFareClass, UserFareClass.student);
  });

  test('a photo that arrives after signing out is dropped', () async {
    build(role: 'commuter');
    await repository.signIn(
      email: 'driver@example.test',
      password: 'synthetic',
    );
    state.reset();
    extras.complete();
    await pumpEventQueue(times: 50);
    expect(state.currentUser, isNull);
  });

  testWidgets('a late profile cannot overwrite the session after timeout', (
    tester,
  ) async {
    build(role: 'driver', stall: true);
    final attempt = repository.restoreProfile(
      User(
        id: 'user-1',
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: '2026-09-01T00:00:00Z',
      ),
    );
    final timedOut = expectLater(attempt, throwsA(isA<TimeoutException>()));
    await tester.pump(const Duration(seconds: 21));
    await timedOut;
    slowProfile.complete();
    await tester.pump();
    expect(state.currentUser, isNull);
  });
}
