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

// The driver's offer card shows the rider's photo before Accept, so the
// photo loads from driver_assigned on and is not fetched again on accept.

class _NoGps implements LocationRepository {
  @override
  Future<bool> hasPermission() async => false;
  @override
  Future<LocationFix> currentLocation() => throw StateError('no GPS in tests');
}

Map<String, dynamic> _trip(String status) => {
  'id': 'offer-1',
  'rider_id': 'rider-1',
  'driver_id': 'driver',
  'status': status,
  'requested_at': '2026-12-28T00:00:00Z',
  'accept_by': '2099-01-01T00:00:00Z',
  'pickup_label': 'Pickup',
  'pickup_lat': 14.2116,
  'pickup_lng': 121.1652,
  'destination_label': 'Destination',
  'destination_lat': 14.2200,
  'destination_lng': 121.1700,
  'rider_display_name': 'Rider',
};

void main() {
  late SupabaseClient client;
  late DemoState state;
  late SupabaseRideRepository rides;
  final avatarCalls = <String>[];

  setUp(() async {
    avatarCalls.clear();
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
        if (path.endsWith('/trip_counterpart_avatar_path')) {
          avatarCalls.add(jsonDecode(request.body)['p_trip_id'] as String);
          data = 'rider.png';
        } else if (path.contains('/object/sign/')) {
          data = {'signedURL': '/object/sign/profile-photos/rider.png?t=1'};
        } else if (path.endsWith('/token')) {
          data = {
            'access_token': 'test-token',
            'refresh_token': 'test-refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': 'driver',
              'email': 'driver@example.test',
              'aud': 'authenticated',
              'role': 'authenticated',
              'app_metadata': {},
              'user_metadata': {},
              'created_at': '2026-09-01T00:00:00Z',
            },
          };
        } else if (path.contains('/rpc/')) {
          data = null;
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
      email: 'driver@example.test',
      password: 'test',
    );
    state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@example.test',
        displayName: 'Driver',
        role: DemoRole.driver,
      ),
    );
    rides = SupabaseRideRepository(
      client,
      state,
      _NoGps(),
      const MockFareRepository(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  tearDown(() async {
    rides.dispose();
    state.dispose();
    await client.dispose();
  });

  Future<void> settle() async {
    for (var i = 0; i < 40 && state.liveCounterpartAvatarUrl == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('an offer loads the rider photo once, kept through accept', () async {
    rides.receiveTripsForTest([_trip('driver_assigned')]);
    await settle();
    expect(avatarCalls, ['offer-1']);
    expect(state.liveCounterpartAvatarUrl, contains('rider.png'));

    final seen = rides.offerSeenAt('offer-1');
    expect(seen, isNotNull);
    // A replayed snapshot keeps the first arrival time for the countdown.
    rides.receiveTripsForTest([_trip('driver_assigned')]);
    expect(rides.offerSeenAt('offer-1'), seen);

    rides.receiveTripsForTest([_trip('accepted')]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(rides.offerSeenAt('offer-1'), isNull);
    expect(avatarCalls, ['offer-1']);
    expect(state.liveCounterpartAvatarUrl, contains('rider.png'));
  });

  test('a declined or expired offer drops the photo', () async {
    rides.receiveTripsForTest([_trip('driver_assigned')]);
    await settle();
    rides.receiveTripsForTest([_trip('searching_driver')]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(state.liveCounterpartAvatarUrl, isNull);
  });
}
