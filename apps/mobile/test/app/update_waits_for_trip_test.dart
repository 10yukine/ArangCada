import 'package:arangcada/app/router.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/mock/mock_fare_repository.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/domain/state/driver_trip_state_machine.dart';
import 'package:flutter_test/flutter_test.dart';

// Raising min_mobile_build sends everyone on an older build to the update
// screen. Someone on a ride keeps the trip screens until it ends.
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
}
