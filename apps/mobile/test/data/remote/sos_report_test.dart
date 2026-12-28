import 'dart:async';
import 'dart:convert';

import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/mock/mock_fare_repository.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// An SOS goes out without waiting on a slow GPS fix, and a retry after a
// dropped reply reuses the same idempotency key, so create_sos_report returns
// the first report instead of filing a second one.

class _SlowGps implements LocationRepository {
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<LocationFix> currentLocation() => Completer<LocationFix>().future;
}

void main() {
  late SupabaseClient client;
  late DemoState state;
  late SupabaseRideRepository rides;
  final keys = <String>[];
  var failNext = false;

  setUp(() async {
    keys.clear();
    failNext = false;
    SupabaseRideRepository.sosLocationWait = const Duration(milliseconds: 50);
    client = SupabaseClient(
      'https://example.test',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      realtimeClientOptions: RealtimeClientOptions(
        transport: (_, _) => throw StateError('no realtime in tests'),
      ),
      httpClient: MockClient((request) async {
        Object? data = [];
        final path = request.url.path;
        if (path.endsWith('/create_sos_report')) {
          final body = jsonDecode(request.body) as Map;
          keys.add(body['p_idempotency_key'] as String);
          expect(body['p_lat'], isNull);
          if (failNext) {
            failNext = false;
            return http.Response('Gateway Timeout', 504, request: request);
          }
          data = {'id': 'sos-1'};
        } else if (path.endsWith('/token')) {
          data = {
            'access_token': 'test-token',
            'refresh_token': 'test-refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': 'rider',
              'email': 'rider@example.test',
              'aud': 'authenticated',
              'role': 'authenticated',
              'app_metadata': {},
              'user_metadata': {},
              'created_at': '2026-09-01T00:00:00Z',
            },
          };
        }
        return http.Response(
          jsonEncode(data),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    await client.auth.signInWithPassword(
      email: 'rider@example.test',
      password: 'test',
    );
    state = DemoState(
      initialUser: const DemoUser(
        email: 'rider@example.test',
        displayName: 'Rider',
        role: DemoRole.commuter,
      ),
    );
    state.liveTripId = 'trip-1';
    rides = SupabaseRideRepository(
      client,
      state,
      _SlowGps(),
      const MockFareRepository(),
    );
  });

  tearDown(() async {
    SupabaseRideRepository.sosLocationWait = const Duration(seconds: 4);
    rides.dispose();
    state.dispose();
    await client.dispose();
  });

  test('closing a session during GPS lookup prevents a late report', () async {
    final send = rides.createSafetyReport('harassment');
    await client.auth.signOut(scope: SignOutScope.local);
    await expectLater(send, throwsStateError);
    expect(keys, isEmpty);
  });

  test('a slow GPS fix does not hold the report back', () async {
    final sent = Stopwatch()..start();
    await rides.createSafetyReport('harassment');
    expect(sent.elapsed, lessThan(const Duration(seconds: 2)));
    expect(keys, hasLength(1));
  });

  test(
    'a retry after a failed send reuses the key; the next report does not',
    () async {
      failNext = true;
      await expectLater(
        rides.createSafetyReport('harassment'),
        throwsA(anything),
      );
      await rides.createSafetyReport('harassment');
      expect(keys, hasLength(2));
      expect(keys[1], keys[0]);
      await rides.createSafetyReport('reckless_driving');
      expect(keys, hasLength(3));
      expect(keys[2], isNot(keys[0]));
    },
  );
}
