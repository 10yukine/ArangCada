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
  final end = DateTime.utc(2026, 12, 29);
  late DateTime server;
  late Map<String, dynamic> terminal;
  String? refusal;

  setUp(() async {
    keys.clear();
    refusal = null;
    terminal = {
      'id': 'trip-1',
      'rider_id': 'rider',
      'driver_id': 'driver',
      'destination_lat': 1.0,
      'destination_lng': 1.0,
      'status': 'cancelled_by_rider',
      'ended_at': end.toIso8601String(),
    };
    server = end.add(const Duration(minutes: 4));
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
        if (path.endsWith('/cancel_ride')) {
          data = terminal;
        } else if (path.endsWith('/create_sos_report')) {
          final body = jsonDecode(request.body) as Map;
          expect(body['p_trip_id'], 'trip-1');
          keys.add(body['p_idempotency_key'] as String);
          expect(
            body.keys,
            unorderedEquals([
              'p_trip_id',
              'p_reason',
              'p_lat',
              'p_lng',
              'p_accuracy_meters',
              'p_idempotency_key',
            ]),
          );
          if (refusal != null) {
            return http.Response(
              jsonEncode({'code': refusal, 'message': 'Unavailable'}),
              400,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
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
      rideNow: () => server,
    );
  });

  tearDown(() async {
    SupabaseRideRepository.sosLocationWait = const Duration(seconds: 4);
    rides.dispose();
    state.dispose();
    await client.dispose();
  });

  test('closing a session during GPS lookup prevents a late report', () async {
    final send = rides.createSafetyReport('harassment', tripId: 'trip-1');
    await client.auth.signOut(scope: SignOutScope.local);
    await expectLater(send, throwsStateError);
    expect(keys, isEmpty);
  });

  test('a slow GPS fix does not hold the report back', () async {
    final sent = Stopwatch()..start();
    await rides.createSafetyReport('harassment', tripId: 'trip-1');
    expect(sent.elapsed, lessThan(const Duration(seconds: 2)));
    expect(keys, hasLength(1));
  });

  test(
    'a retry after a failed send reuses the key; the next report does not',
    () async {
      failNext = true;
      await expectLater(
        rides.createSafetyReport('harassment', tripId: 'trip-1'),
        throwsA(anything),
      );
      await rides.createSafetyReport('harassment', tripId: 'trip-1');
      expect(keys, hasLength(2));
      expect(keys[1], keys[0]);
      await rides.createSafetyReport('reckless_driving', tripId: 'trip-1');
      expect(keys, hasLength(3));
      expect(keys[2], isNot(keys[0]));
    },
  );

  test(
    'a lost reply retries the same key and trip even after replacement',
    () async {
      Future<void> report({bool retry = false}) => rides.createSafetyReport(
        'harassment',
        tripId: 'trip-1',
        retry: retry,
      );
      failNext = true;
      await expectLater(report(), throwsA(isA<PostgrestException>()));
      state.liveTripId = null;
      await expectLater(
        rides.createSafetyReport('other', tripId: 'trip-1', retry: true),
        throwsStateError,
      );
      await expectLater(
        rides.createSafetyReport('harassment', tripId: 'another', retry: true),
        throwsStateError,
      );
      state.liveTripId = 'replacement';
      await report(retry: true);
      expect(keys, hasLength(2));
      expect(keys.last, keys.first);
      await expectLater(report(retry: true), throwsStateError);
      await expectLater(report(), throwsStateError);
      expect(keys, hasLength(2));
    },
  );

  test(
    'a first send rechecks the trip after GPS and never keeps an unsent key',
    () async {
      final first = rides.createSafetyReport('harassment', tripId: 'trip-1');
      state.liveTripId = null;
      await expectLater(first, throwsStateError);
      await expectLater(
        rides.createSafetyReport('harassment', tripId: 'trip-1', retry: true),
        throwsStateError,
      );
      expect(keys, isEmpty);
    },
  );

  test(
    'cancel RPC row supports a pinned report, then only a retry outside the window',
    () async {
      await rides.cancelRide();
      state.liveTripId = null;
      failNext = true;
      Future<void> send({bool retry = false}) => rides.createSafetyReport(
        'harassment',
        tripId: 'trip-1',
        retry: retry,
      );
      await expectLater(send(), throwsA(isA<PostgrestException>()));
      server = end.add(const Duration(minutes: 10));
      await expectLater(send(), throwsStateError);
      await send(retry: true);
      expect(keys, hasLength(2));
      expect(keys.last, keys.first);
    },
  );

  test('a refusal retires the held key', () async {
    refusal = '22023';
    await expectLater(
      rides.createSafetyReport('harassment', tripId: 'trip-1'),
      throwsA(isA<PostgrestException>()),
    );
    await expectLater(
      rides.createSafetyReport('harassment', tripId: 'trip-1', retry: true),
      throwsStateError,
    );
    expect(keys, hasLength(1));
  });

  test(
    'no post-trip send with a missing end or unrelated participant',
    () async {
      terminal.remove('ended_at');
      await rides.cancelRide();
      await expectLater(
        rides.createSafetyReport('harassment', tripId: 'trip-1'),
        throwsStateError,
      );
      terminal['ended_at'] = end.toIso8601String();
      terminal['rider_id'] = 'someone-else';
      await rides.cancelRide();
      await expectLater(
        rides.createSafetyReport('harassment', tripId: 'trip-1'),
        throwsStateError,
      );
      expect(keys, isEmpty);
    },
  );
}
