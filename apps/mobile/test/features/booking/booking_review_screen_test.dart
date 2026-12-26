import 'dart:async';

import 'package:arangcada/app/mobile_settings.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/features/booking/booking_review_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _PendingRide implements SupabaseRideRepository {
  final request = Completer<void>();
  int calls = 0;
  @override
  Future<void> requestRide(DemoBooking booking) {
    calls++;
    return request.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'confirmation stays reachable and ignores duplicate taps while sending',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = DemoState();
      addTearDown(state.dispose);
      state.setActiveBooking(
        DemoBooking.draft(
          pickupName: 'A long pickup address in Calamba City',
          destinationName: 'A long destination address near the city centre',
          rideType: RideType.special,
          passengerCount: 4,
          userFareClass: UserFareClass.regular,
          paymentMethod: PaymentMethod.cash,
          fareQuote: const FareCalculator().quote(
            distanceMeters: 2400,
            rideType: RideType.special,
            passengerCount: 4,
            discountClass: DiscountClass.full,
          ),
        ),
      );
      final rides = _PendingRide();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(rides),
          ],
          child: MaterialApp(
            theme: AppTheme.current,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.5)),
              child: child!,
            ),
            home: const BookingReviewScreen(),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      // Beta is cash only: stated plainly, with no dead Digital option.
      await tester.scrollUntilVisible(find.text('Cash · pay your driver'), 200);
      expect(find.text('Digital'), findsNothing);
      expect(find.text('Request Ride').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Request Ride'));
      await tester.tap(find.text('Request Ride'));
      await tester.pump();
      expect(rides.calls, 1);
      expect(find.text('Sending request…'), findsOneWidget);
      rides.request.completeError(
        StateError('Request unavailable. Try again.'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Request unavailable. Try again.'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the review says what the pickup charge can add, when charged', (
    tester,
  ) async {
    Future<void> show() async {
      final state = DemoState();
      addTearDown(state.dispose);
      state.setActiveBooking(
        DemoBooking.draft(
          pickupName: 'Pickup',
          destinationName: 'Destination',
          rideType: RideType.special,
          passengerCount: 1,
          userFareClass: UserFareClass.regular,
          paymentMethod: PaymentMethod.cash,
          fareQuote: const FareCalculator().quote(
            distanceMeters: 2400,
            rideType: RideType.special,
            passengerCount: 1,
            discountClass: DiscountClass.full,
          ),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(_PendingRide()),
          ],
          child: MaterialApp(
            theme: AppTheme.current,
            home: const BookingReviewScreen(),
          ),
        ),
      );
    }

    addTearDown(() {
      pickupFreeMeters.value = 0;
      pickupChargeMaxMeters.value = 0;
    });
    await show();
    expect(find.text('LGU fare · locked when you request'), findsOneWidget);

    pickupFreeMeters.value = 500;
    pickupChargeMaxMeters.value = 2500;
    await show();
    expect(find.text('₱68.00'), findsOneWidget);
    expect(
      find.text(
        'Trip fare. If your driver is more than 500 m away, a pickup charge '
        'of up to ₱20.00 is added.',
      ),
      findsOneWidget,
    );
    expect(find.text('LGU fare · locked when you request'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a changed policy must be reviewed before a request is sent', (
    tester,
  ) async {
    appFareEnabled.value = false;
    addTearDown(() => appFareEnabled.value = false);
    final state = DemoState();
    addTearDown(state.dispose);
    final booking = DemoBooking.draft(
      pickupName: 'Pickup',
      destinationName: 'Dropoff',
      rideType: RideType.special,
      passengerCount: 4,
      userFareClass: UserFareClass.regular,
      paymentMethod: PaymentMethod.cash,
      fareQuote: const FareCalculator().quote(
        distanceMeters: 1000,
        rideType: RideType.special,
        passengerCount: 4,
        discountClass: DiscountClass.full,
      ),
    );
    state.setActiveBooking(booking);
    final rides = _PendingRide();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
        ],
        child: MaterialApp(
          theme: AppTheme.current,
          home: const BookingReviewScreen(),
        ),
      ),
    );
    appFareEnabled.value = true;
    await tester.pump();
    await tester.tap(find.text('Request Ride'));
    await tester.pumpAndSettle();
    expect(rides.calls, 0);
    expect(booking.fareQuote.partyTotalCentavos, 7500);
    expect(
      find.text('Fare updated. Review the total and request again.'),
      findsOneWidget,
    );
    expect(find.text('₱75.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
