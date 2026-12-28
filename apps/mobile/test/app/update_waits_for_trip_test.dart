import 'dart:async';

import 'package:arangcada/app/app.dart';
import 'package:arangcada/app/mobile_settings.dart';
import 'package:arangcada/app/router.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/mock/mock_fare_repository.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/domain/state/driver_trip_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

// Raising min_mobile_build sends everyone on an older build to the update
// screen. Someone on a ride keeps the trip screens until it ends.
class _Rides extends ChangeNotifier implements SupabaseRideRepository {
  int starts = 0;
  bool known = false;
  bool failed = false;
  @override
  bool get tripsKnown => known;
  @override
  String? get connectionError => failed ? 'down' : null;
  @override
  Map<String, dynamic>? get activeTrip => null;
  @override
  List<Map<String, dynamic>> get trips => const [];
  @override
  bool get heartbeatStale => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  DemoState commuter(BookingStatus status) {
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'rider@example.test',
        displayName: 'Rider',
        role: DemoRole.commuter,
      ),
    );
    state.setActiveBooking(
      DemoBooking.draft(
        pickupName: 'Pickup',
        destinationName: 'Destination',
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
      )..status = status,
    );
    return state;
  }

  test('a rider with a driver on the way or riding keeps the trip', () {
    for (final status in [
      BookingStatus.matched,
      BookingStatus.approaching,
      BookingStatus.inProgress,
    ]) {
      final state = commuter(status);
      addTearDown(state.dispose);
      expect(tripHoldsUpdate(state), isTrue, reason: '$status');
    }
  });

  test('searching, finished or no booking goes to the update screen', () {
    for (final status in [
      BookingStatus.searching,
      BookingStatus.completed,
      BookingStatus.cancelled,
    ]) {
      final state = commuter(status);
      addTearDown(state.dispose);
      expect(tripHoldsUpdate(state), isFalse, reason: '$status');
    }
    final none = DemoState(
      initialUser: const DemoUser(
        email: 'rider@example.test',
        displayName: 'Rider',
        role: DemoRole.commuter,
      ),
    );
    addTearDown(none.dispose);
    expect(tripHoldsUpdate(none), isFalse);
  });

  test('a driver on a trip keeps it; online or offline does not', () {
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@example.test',
        displayName: 'Driver',
        role: DemoRole.driver,
      ),
    );
    addTearDown(state.dispose);
    for (final (status, holds) in [
      (DriverTripStatus.accepted, true),
      (DriverTripStatus.arrivedAtPickup, true),
      (DriverTripStatus.inProgress, true),
      (DriverTripStatus.available, false),
      (DriverTripStatus.incoming, false),
      (DriverTripStatus.offline, false),
      (DriverTripStatus.completed, false),
    ]) {
      state.driverTrip.status = status;
      expect(tripHoldsUpdate(state), holds, reason: '$status');
    }
  });

  group('cold start with a required update', () {
    late Completer<void> restoring;
    late DemoState state;
    late _Rides rides;
    late ProviderContainer container;

    Future<GoRouter> start(WidgetTester tester) async {
      restoring = Completer<void>();
      state = DemoState();
      rides = _Rides();
      container = ProviderContainer(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          sessionRestorationProvider.overrideWith((ref) => restoring.future),
          liveRideRepositoryProvider.overrideWith((ref) {
            rides.starts++;
            return rides;
          }),
          chatRepositoryProvider.overrideWith(
            (ref) => ref.watch(localChatRepositoryProvider),
          ),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(state.dispose);
      addTearDown(() => updateRequired.value = false);
      updateRequired.value = true;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ArangCadaApp(),
        ),
      );
      final router = container.read(appRouterProvider);
      await tester.pump();
      expect(router.routeInformationProvider.value.uri.path, '/splash');
      state.setCurrentUser(
        const DemoUser(
          email: 'rider@example.test',
          displayName: 'Rider',
          role: DemoRole.commuter,
          phoneVerified: true,
        ),
      );
      restoring.complete();
      await tester.pump();
      await tester.pump();
      return router;
    }

    String at(GoRouter router) =>
        router.routeInformationProvider.value.uri.path;

    testWidgets('waits on the splash for the trips snapshot', (tester) async {
      final router = await start(tester);
      expect(rides.starts, 1);
      expect(at(router), '/splash');
      // No ride under way: the update screen.
      rides.known = true;
      rides.notifyListeners();
      await tester.pump();
      expect(at(router), '/update-required');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a ride found in the snapshot keeps the trip', (tester) async {
      final router = await start(tester);
      expect(at(router), '/splash');
      final ride = commuter(BookingStatus.inProgress);
      addTearDown(ride.dispose);
      state.setActiveBooking(ride.activeBooking!);
      rides.known = true;
      rides.notifyListeners();
      await tester.pump();
      expect(at(router), isNot('/update-required'));
      expect(at(router), isNot('/splash'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('offline, the update screen comes after the timeout', (
      tester,
    ) async {
      final router = await start(tester);
      await tester.pump(updateTripCheckTimeout - const Duration(seconds: 1));
      expect(at(router), '/splash');
      await tester.pump(const Duration(seconds: 2));
      expect(at(router), '/update-required');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a flag that arrives after Home waits for the snapshot too', (
      tester,
    ) async {
      restoring = Completer<void>();
      state = DemoState();
      rides = _Rides();
      container = ProviderContainer(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          sessionRestorationProvider.overrideWith((ref) => restoring.future),
          liveRideRepositoryProvider.overrideWith((ref) => rides),
          chatRepositoryProvider.overrideWith(
            (ref) => ref.watch(localChatRepositoryProvider),
          ),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(state.dispose);
      addTearDown(() => updateRequired.value = false);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ArangCadaApp(),
        ),
      );
      final router = container.read(appRouterProvider);
      state.setCurrentUser(
        const DemoUser(
          email: 'rider@example.test',
          displayName: 'Rider',
          role: DemoRole.commuter,
          phoneVerified: true,
        ),
      );
      restoring.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(at(router), '/home');
      updateRequired.value = true;
      await tester.pump(const Duration(milliseconds: 600));
      expect(at(router), '/splash');
      final ride = commuter(BookingStatus.inProgress);
      addTearDown(ride.dispose);
      state.setActiveBooking(ride.activeBooking!);
      rides.known = true;
      rides.notifyListeners();
      await tester.pump(const Duration(seconds: 1));
      expect(at(router), '/home');
      ride.activeBooking!.status = BookingStatus.completed;
      state.setActiveBooking(ride.activeBooking!);
      await tester.pump(const Duration(seconds: 1));
      expect(at(router), '/update-required');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a failed trips feed does not hold the splash', (tester) async {
      final router = await start(tester);
      rides.failed = true;
      rides.notifyListeners();
      await tester.pump();
      expect(at(router), '/update-required');
      await tester.pumpWidget(const SizedBox());
    });
  });
}
