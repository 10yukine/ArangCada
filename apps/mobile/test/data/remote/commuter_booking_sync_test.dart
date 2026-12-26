import 'dart:convert';
import 'package:arangcada/app/mobile_settings.dart';

import 'package:arangcada/core/geo/haversine.dart';
import 'package:arangcada/core/network/api_exceptions.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/mock/mock_fare_repository.dart';
import 'package:arangcada/data/remote/supabase_auth_repository.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/data/repositories/geocoding_repository.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _NoGps implements LocationRepository {
  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<LocationFix> currentLocation() async => throw const LocationFailure(
    LocationFailureReason.permissionDenied,
    'not used',
  );
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

class _OtherGeocoder implements GeocodingRepository {
  int reverseLookups = 0;

  @override
  Future<GeocodedPlace?> reverse(GeoCoordinate coordinate) async {
    reverseLookups++;
    return const GeocodedPlace(
      id: 'other',
      name: 'From another map service',
      context: 'Calamba',
      coordinate: null,
    );
  }

  @override
  Future<List<GeocodedPlace>> search(String query) async => const [];

  @override
  Future<GeoCoordinate?> locate(GeocodedPlace place) async => place.coordinate;

  @override
  Future<GeocodedPlace?> refresh(String placeId) async => null;
}

void main() {
  late SupabaseClient client;
  late DemoState state;
  // What request_ride answers with: a status code and a body.
  late (int, Object) requestRideAnswer;
  var profile = <String, dynamic>{};
  var claims = <Map<String, dynamic>>[];
  Object? photoLinkSeconds;
  Map<String, dynamic>? requestRideBody;
  Map<String, dynamic>? passengerCountBody;
  // Runs while request_ride is answering, to change things mid-request.
  void Function()? duringRequestRide;

  setUp(() async {
    duringRequestRide = null;
    appFareEnabled.value = false;
    photoLinkSeconds = null;
    requestRideBody = null;
    passengerCountBody = null;
    profile = {'role': 'commuter', 'display_name': 'Test Rider'};
    claims = [];
    client = SupabaseClient(
      'https://example.test',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      // No realtime server here. Refuse at once instead of dialling a real
      // socket: a dial still pending at tearDown hangs client.dispose().
      realtimeClientOptions: RealtimeClientOptions(
        transport: (_, _) => throw StateError('no realtime in tests'),
      ),
      httpClient: MockClient((request) async {
        dynamic data = [];
        var status = 200;
        final path = request.url.path;
        if (path.endsWith('/token')) {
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
        } else if (path.endsWith('/rpc/request_ride')) {
          requestRideBody = jsonDecode(request.body) as Map<String, dynamic>;
          duringRequestRide?.call();
          (status, data) = requestRideAnswer;
        } else if (path.endsWith('/rpc/set_trip_passenger_count')) {
          passengerCountBody = jsonDecode(request.body) as Map<String, dynamic>;
          data = {
            'id': passengerCountBody!['p_trip_id'],
            'status': 'searching_driver',
            'passenger_count': passengerCountBody!['p_passenger_count'],
          };
        } else if (path.endsWith('/profiles')) {
          data = profile;
        } else if (path.endsWith('/fare_class_claims')) {
          data = claims.isEmpty ? null : claims.first;
        } else if (path.endsWith('/driver_profiles')) {
          data = {
            'toda_zones': {'name': 'Test TODA'},
          };
        } else if (path.contains('/object/sign/')) {
          photoLinkSeconds = (jsonDecode(request.body) as Map)['expiresIn'];
          data = {'signedURL': '/object/sign/profile-photos/x?token=t'};
        }
        return http.Response(
          jsonEncode(data),
          status,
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
        displayName: 'Test Rider',
        role: DemoRole.commuter,
      ),
    );
    state.setDestination(DemoData.places.first);
  });

  tearDown(() async {
    state.dispose();
    await client.dispose();
  });

  Future<(SupabaseRideRepository, DemoBooking)> book({
    GeocodingRepository? geocoding,
  }) async {
    final rides = SupabaseRideRepository(
      client,
      state,
      _NoGps(),
      const MockFareRepository(),
      geocoding: geocoding,
    );
    addTearDown(rides.dispose);
    await settle();
    final booking = DemoBooking.draft(
      pickupName: state.pickup.name,
      destinationName: state.destination!.name,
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
    );
    state.setActiveBooking(booking);
    return (rides, booking);
  }

  // The server bills an approved rider the discounted fare and the driver's
  // offer card shows it. The rider's screens must show the same amount.
  test('the fare shown after booking is the one the server set', () async {
    requestRideAnswer = (
      200,
      {
        'id': 'trip-1',
        'status': 'searching_driver',
        'fare_estimate': 54.0,
        'pickup_lat': 14.2117,
        'pickup_lng': 121.1653,
        'destination_lat': 14.22,
        'destination_lng': 121.17,
      },
    );
    final (rides, booking) = await book();
    expect(booking.fareQuote.partyTotalCentavos, isNot(5400));

    await rides.requestRide(booking);

    expect(booking.fareQuote.partyTotalCentavos, 5400);
    expect(booking.fareQuote.unitFareCentavos, 5400);
  });

  test('the first driver offer includes the reviewed party size', () async {
    requestRideAnswer = (
      200,
      {'id': 'trip-1', 'status': 'searching_driver', 'fare_estimate': 60.0},
    );
    final (rides, booking) = await book();
    await rides.requestRide(booking);
    expect(requestRideBody!['p_passenger_count'], 1);
    expect(requestRideBody!['p_expected_app_fare'], false);
    expect(passengerCountBody, isNull);

    final party = DemoBooking.draft(
      pickupName: state.pickup.name,
      destinationName: state.destination!.name,
      rideType: RideType.special,
      passengerCount: 3,
      userFareClass: UserFareClass.regular,
      paymentMethod: PaymentMethod.cash,
      fareQuote: booking.fareQuote,
    );
    requestRideAnswer = (
      200,
      {
        'id': 'trip-1',
        'status': 'searching_driver',
        'passenger_count': 3,
        'fare_estimate': 60.0,
      },
    );
    await rides.requestRide(party);
    expect(requestRideBody!['p_passenger_count'], 3);
    expect(passengerCountBody, isNull);
    expect(rides.activeTrip?['passenger_count'], 3);
  });

  test(
    'the reviewed policy and count stay together during a settings refresh',
    () async {
      requestRideAnswer = (
        200,
        {'id': 'trip-1', 'status': 'searching_driver', 'passenger_count': 3},
      );
      final (rides, booking) = await book();
      booking.passengerCount = 3;
      duringRequestRide = () => appFareEnabled.value = true;
      addTearDown(() => appFareEnabled.value = false);
      await rides.requestRide(booking);
      expect(requestRideBody!['p_passenger_count'], 3);
      expect(requestRideBody!['p_expected_app_fare'], false);
      expect(passengerCountBody, isNull);
    },
  );

  test(
    'party count is sent with the policy and server breakdown replaces preview',
    () async {
      appFareEnabled.value = true;
      addTearDown(() => appFareEnabled.value = false);
      requestRideAnswer = (
        200,
        {
          'id': 'trip-1',
          'status': 'searching_driver',
          'fare_estimate': 75,
          'base_trip_fare': 60,
          'service_supplement': 10,
          'system_fee': 5,
          'passenger_count': 4,
          'app_fare_version': 'app-fare-v1',
        },
      );
      final (rides, booking) = await book();
      booking.passengerCount = 4;
      await rides.requestRide(booking);
      expect(requestRideBody!['p_passenger_count'], 4);
      expect(requestRideBody!['p_expected_app_fare'], true);
      expect(
        passengerCountBody,
        isNull,
        reason: 'the count already went with request_ride',
      );
      expect(booking.fareQuote.partyTotalCentavos, 7500);
      expect(booking.fareQuote.unitFareCentavos, 6000);
      expect(booking.fareQuote.systemFeeCentavos, 500);
      expect(booking.fareQuote.driverReceiptsCentavos, 7000);
      expect(booking.fareQuote.passengerCount, 4);
    },
  );

  // A driver from beyond the free distance: the server adds the pickup charge
  // to the fare and says how far the driver was (20261117100000). The rider's
  // screens show what the server said, not an amount worked out on the phone.
  test('the pickup charge and the driver distance are the server’s', () async {
    requestRideAnswer = (
      200,
      {
        'id': 'trip-1',
        'status': 'searching_driver',
        'fare_estimate': 78.0,
        'pickup_fare': 10,
        'pickup_distance_m': 1800,
        'pickup_lat': 14.2117,
        'pickup_lng': 121.1653,
        'destination_lat': 14.22,
        'destination_lng': 121.17,
      },
    );
    final (rides, booking) = await book();
    expect(booking.pickupChargeCentavos, 0);
    expect(booking.pickupDistanceMeters, isNull);

    await rides.requestRide(booking);

    expect(booking.fareQuote.partyTotalCentavos, 7800);
    expect(booking.pickupChargeCentavos, 1000);
    expect(booking.pickupDistanceMeters, 1800);
  });

  // Google's place name may not be stored, and its coordinate may not go to
  // another map service to fetch a label.
  test('a Google destination is sent in the rider own words', () async {
    requestRideAnswer = (
      200,
      {'id': 'trip-1', 'status': 'searching_driver', 'fare_estimate': 54.0},
    );
    final geocoder = _OtherGeocoder();
    state.setDestination(
      DemoPlace(
        id: 'google:p1',
        name: 'SM City Calamba',
        address: 'National Highway',
        coordinate: const GeoCoordinate(latitude: 14.2046, longitude: 121.1553),
        googleRetrievedAt: DateTime.now(),
        riderText: 'sm calamba',
      ),
    );
    final (rides, booking) = await book(geocoding: geocoder);

    await rides.requestRide(booking);

    expect(requestRideBody!['p_destination_label'], 'sm calamba');
    expect(geocoder.reverseLookups, 0);

    // Without the rider's words the label is generic, still with no lookup.
    state.setDestination(
      DemoPlace(
        id: 'google:p2',
        name: 'Calamba City Hall',
        address: 'Real',
        coordinate: const GeoCoordinate(latitude: 14.2117, longitude: 121.1653),
        googleRetrievedAt: DateTime.now(),
      ),
    );
    final again = DemoBooking.draft(
      pickupName: state.pickup.name,
      destinationName: state.destination!.name,
      rideType: RideType.special,
      passengerCount: 1,
      userFareClass: UserFareClass.regular,
      paymentMethod: PaymentMethod.cash,
      fareQuote: booking.fareQuote,
    );
    await rides.requestRide(again);
    expect(requestRideBody!['p_destination_label'], 'Destination');
    expect(geocoder.reverseLookups, 0);
  });

  // trips_one_active_per_rider. This used to read "Something went wrong".
  test('booking while another ride is still open says so', () async {
    requestRideAnswer = (
      409,
      {'code': '23505', 'message': 'duplicate key value'},
    );
    final (rides, booking) = await book();

    await expectLater(
      rides.requestRide(booking),
      throwsA(
        isA<ApiRejectedException>().having(
          (error) => error.message,
          'message',
          contains('already have a ride in progress'),
        ),
      ),
    );
  });

  test('an approved discount is what the booking screens quote with', () async {
    profile['fare_class'] = 'discounted';
    claims = [
      {
        'id': 'claim-1',
        'requested_class': 'senior_citizen',
        'status': 'approved',
        'created_at': '2026-09-20T00:00:00Z',
      },
    ];

    await SupabaseAuthRepository(
      client,
      state,
    ).restoreProfile(client.auth.currentUser!, waitForExtras: true);

    expect(state.userFareClass, UserFareClass.seniorCitizen);
    expect(state.userFareClass.discountClass, DiscountClass.discounted);
  });

  test(
    'a rider with no approved discount is quoted the regular fare',
    () async {
      profile['fare_class'] = 'standard';

      await SupabaseAuthRepository(
        client,
        state,
      ).restoreProfile(client.auth.currentUser!);

      expect(state.userFareClass, UserFareClass.regular);
    },
  );

  // Both were found on a phone: the photo link lasted five minutes while the
  // app showed it for hours, and the header took the TODA from the last trip.
  test('a driver profile has its TODA and a photo link that lasts', () async {
    profile = {
      'role': 'driver',
      'display_name': 'Test Driver',
      'avatar_path': 'rider/1.jpg',
    };

    final user = await SupabaseAuthRepository(
      client,
      state,
    ).restoreProfile(client.auth.currentUser!, waitForExtras: true);

    expect(state.driverTodaName, 'Test TODA');
    expect(user.avatarUrl, contains('token=t'));
    expect(photoLinkSeconds, greaterThan(24 * 3600));
  });

  test('a rider has no TODA', () async {
    state.driverTodaName = 'left over';

    await SupabaseAuthRepository(
      client,
      state,
    ).restoreProfile(client.auth.currentUser!);

    expect(state.driverTodaName, isNull);
  });
}
