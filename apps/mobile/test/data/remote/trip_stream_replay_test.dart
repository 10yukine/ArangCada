import 'dart:async';
import 'dart:convert';

import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/mock/mock_fare_repository.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// supabase's stream builder re-fetches every row from PostgREST after a
// realtime reconnect (supabase_stream_builder.dart, `_wasSubscribed`). These
// tests feed the trips handler the same rows again, the way that re-fetch
// does, and check that a trip which already closed isn't applied a second
// time over whatever the rider has started since.

class _NoGps implements LocationRepository {
  @override
  Future<bool> hasPermission() async => false;
  @override
  Future<LocationFix> currentLocation() => throw StateError('no GPS in tests');
}

Map<String, dynamic> _trip(String status, {String id = 'trip-1'}) => {
  'id': id,
  'rider_id': 'rider',
  'driver_id': 'driver-1',
  'status': status,
  'requested_at': '2026-12-27T00:00:00Z',
  'pickup_label': 'Old pickup',
  'pickup_lat': 14.2116,
  'pickup_lng': 121.1652,
  'destination_label': 'Old destination',
  'destination_lat': 14.2200,
  'destination_lng': 121.1700,
};

void main() {
  late SupabaseClient client;
  late DemoState state;
  late SupabaseRideRepository rides;
  var failSnapshot = false;
  Completer<Map<String, dynamic>>? dispatchReply;
  var tripReads = 0;
  var availabilityReads = 0;

  setUp(() async {
    dispatchReply = null;
    tripReads = 0;
    availabilityReads = 0;
    client = SupabaseClient(
      'https://example.test',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      realtimeClientOptions: RealtimeClientOptions(
        transport: (_, _) => throw StateError('no realtime in tests'),
      ),
      httpClient: MockClient((request) async {
        Object? data = [];
        if (request.url.path.endsWith('/rpc/retry_dispatch')) {
          data = await dispatchReply!.future;
        }
        if (request.url.path.endsWith('/trips')) {
          tripReads++;
          if (failSnapshot) {
            failSnapshot = false;
            // A gateway timeout closes the SDK stream (unlike a single
            // ClientException, which PostgREST retries internally).
            return http.Response('Gateway Timeout', 504);
          }
          if (tripReads > 1) data = [_trip('in_progress')];
        }
        if (request.url.path.endsWith('/driver_availability') &&
            tripReads > 1) {
          if (++availabilityReads == 1) {
            return http.Response('Gateway Timeout', 504);
          }
          data = [
            {'latitude': 14.21, 'longitude': 121.16},
          ];
        }
        if (request.url.path.endsWith('/token')) {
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
        displayName: 'Commuter',
        role: DemoRole.commuter,
      ),
    );
    state.setActiveBooking(
      DemoBooking.draft(
        pickupName: 'Old pickup',
        destinationName: 'Old destination',
        rideType: RideType.special,
        passengerCount: 1,
        userFareClass: UserFareClass.regular,
        paymentMethod: PaymentMethod.cash,
        fareQuote: const MockFareRepository().quote(
          distanceMeters: 3000,
          rideType: RideType.special,
          passengerCount: 1,
          discountClass: DiscountClass.full,
        ),
      )..status = BookingStatus.inProgress,
    );
    state.liveTripId = 'trip-1';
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

  test('a failed trip snapshot recovers without restarting the app', () async {
    rides.dispose();
    tripReads = 0;
    failSnapshot = true;
    rides = SupabaseRideRepository(
      client,
      state,
      _NoGps(),
      const MockFareRepository(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(rides.connectionError, isNotNull);
    for (var i = 0; i < 120 && state.liveDriverLocation == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(tripReads, 2);
    expect(rides.activeTrip?['id'], 'trip-1');
    // The fake WebSocket always fails. Verify both HTTP snapshots,
    // independently of the continuing realtime error.
    expect(availabilityReads, 2);
    expect(state.liveDriverLocation?.latitude, 14.21);
  });

  Map<String, dynamic> version(String status, int minute) => {
    ..._trip(status),
    'updated_at': '2026-12-27T00:0$minute:00Z',
  };

  test('out-of-order snapshots cannot rewind or reopen a trip', () {
    rides.receiveTripsForTest([version('in_progress', 3)]);
    rides.receiveTripsForTest([version('accepted', 1)]);
    expect(state.activeBooking?.status, BookingStatus.inProgress);
    expect(rides.trips.single['status'], 'in_progress');
    expect(rides.activeTrip?['status'], 'in_progress');
    rides.receiveTripsForTest([version('completed', 4)]);
    rides.receiveTripsForTest([version('in_progress', 3)]);
    expect(state.activeBooking?.status, BookingStatus.completed);
    expect(rides.trips.single['status'], 'completed');
    expect(rides.activeTrip?['status'], 'completed');
  });

  test('a late search reply cannot replace the restored ride', () async {
    rides.receiveTripsForTest([version('searching_driver', 1)]);
    final response = dispatchReply = Completer<Map<String, dynamic>>();
    final request = rides.retryDispatch();
    rides.receiveTripsForTest([version('in_progress', 3)]);
    response.complete(version('driver_assigned', 2));
    await request;
    expect(state.activeBooking?.status, BookingStatus.inProgress);
    expect(rides.trips.single['status'], 'in_progress');
  });

  test('a different ride gets its own details after a reconnect', () {
    rides.receiveTripsForTest([version('completed', 1)]);
    final previous = state.activeBooking;
    rides.receiveTripsForTest([
      {
        ..._trip('in_progress', id: 'trip-2'),
        'pickup_label': 'Next pickup',
        'destination_label': 'Next destination',
        'passenger_count': 2,
      },
      version('completed', 1),
    ]);
    expect(state.liveTripId, 'trip-2');
    expect(state.activeBooking, isNot(same(previous)));
    expect(state.activeBooking?.destinationName, 'Next destination');
    expect(state.activeBooking?.pickupName, 'Next pickup');
    expect(state.activeBooking?.passengerCount, 2);
    expect(state.activeBooking?.receiptReference, isNull);
    expect(previous?.status, BookingStatus.completed);
  });

  test('a closed trip re-sent after a reconnect is not applied again', () {
    rides.receiveTripsForTest([_trip('in_progress')]);
    rides.receiveTripsForTest([_trip('completed')]);
    expect(state.activeBooking?.status, BookingStatus.completed);
    expect(state.destination?.name, 'Old destination');

    // The rider moves on and picks a new destination for the next ride.
    final next = DemoData.places.last;
    state.setDestination(next);
    expect(state.destination?.name, next.name);

    // Reconnect: the stream re-sends the whole list, closed trip first.
    rides.receiveTripsForTest([_trip('completed')]);
    rides.receiveTripsForTest([_trip('completed')]);

    expect(state.destination?.name, next.name);
    expect(state.activeBooking?.status, BookingStatus.completed);
  });

  test(
    'a re-sent active trip still applies, so a live ride survives a reconnect',
    () {
      rides.receiveTripsForTest([_trip('in_progress')]);
      state.setDestination(DemoData.places.last);
      rides.receiveTripsForTest([_trip('in_progress')]);
      expect(state.destination?.name, 'Old destination');
      expect(state.activeBooking?.status, BookingStatus.inProgress);
    },
  );

  test('the followed trip closes even when newer requests sort above it', () {
    // An offer for an older request: once it closes, three trips requested
    // later sit above it in the list.
    final newer = [
      for (var i = 1; i <= 3; i++)
        {
          ..._trip('completed', id: 'newer-$i'),
          'requested_at': '2026-12-27T0$i:00:00Z',
        },
    ];
    rides.receiveTripsForTest([_trip('in_progress'), ...newer]);
    expect(state.activeBooking?.status, BookingStatus.inProgress);
    rides.receiveTripsForTest([_trip('completed'), ...newer]);
    expect(rides.trips.first['id'], 'newer-3');
    expect(state.activeBooking?.status, BookingStatus.completed);
  });
}
