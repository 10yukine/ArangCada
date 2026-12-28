import 'dart:async';

import 'package:arangcada/app/theme/app_colors.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/core/widgets/sheet_drag_handle.dart';
import 'package:arangcada/core/widgets/drag_sheet_scaffold.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/ride_time_client.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/features/booking/driver_matched_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('Fredoka')
      ..addFont(rootBundle.load('assets/fonts/Fredoka-Variable.ttf'));
    await font.load();
  });

  for (final (width, height, scale, average) in [
    (411.0, 914.0, 1.0, null),
    (320.0, 568.0, 1.5, 4.7),
    (320.0, 568.0, 2.0, 4.7),
  ]) {
    testWidgets('pickup badge and GPS stay above actions at ${scale}x', (
      tester,
    ) async {
      final originalDark = AppColors.dark;
      AppColors.dark = scale == 2.0;
      addTearDown(() => AppColors.dark = originalDark);
      await tester.binding.setSurfaceSize(Size(width, height));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var now = DateTime.utc(2026, 12, 28, 12);
      var clockAvailable = true;
      final state = DemoState(now: () => now)
        ..liveTripId = 'test-trip'
        ..liveDriverName = 'A driver with a very long display name'
        ..liveTodaName = 'A long tricycle association name';
      addTearDown(state.dispose);
      state.setActiveBooking(
        DemoBooking.draft(
            pickupName: 'A long pickup address that wraps on small screens',
            destinationName: 'The destination beyond the southern entrance',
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
          )
          ..status = BookingStatus.approaching
          ..driverAcceptedAt = now.subtract(const Duration(minutes: 2)),
      );
      final rides = _LiveRide();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(rides),
            rideNowProvider.overrideWithValue(
              () => clockAvailable ? now : null,
            ),
            averageRatingProvider.overrideWith(
              (ref, id) => (average: average, total: average == null ? 0 : 9),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.current,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(top: 24, bottom: 24),
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: DriverMatchedScreen(now: () => now),
          ),
        ),
      );
      await tester.pump();

      void expectVisible(String text) {
        final footer = tester.getRect(
          find.widgetWithText(OutlinedButton, 'Message'),
        );
        final bounds = tester.getRect(find.text(text));
        expect(bounds.bottom, lessThan(footer.top), reason: text);
        expect(find.text(text).hitTestable(), findsOneWidget);
      }

      void receive(DateTime updatedAt) {
        state.recordLiveDriverLocation(
          state.pickup.coordinate,
          driverId: 'driver',
          updatedAt: updatedAt.toIso8601String(),
        );
        state.driverChanged();
      }

      expectVisible(average == null ? 'New' : '4.7');
      expectVisible('Waiting for GPS');
      expect(
        find.textContaining('Driver en route').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Live GPS'), findsNothing);
      for (final label in ['Message', 'Call', 'My driver is here']) {
        expect(find.text(label).hitTestable(), findsOneWidget);
        final button = tester.getRect(
          find.widgetWithText(OutlinedButton, label),
        );
        final text = tester.getRect(find.text(label));
        expect(button.contains(text.topLeft), isTrue, reason: label);
        expect(text.bottom, lessThanOrEqualTo(button.bottom), reason: label);
      }
      // The active cancellation button is taller than the expired notice.
      // Badge, GPS and the live action must still fit before expiry, too.
      final acceptedAt = state.activeBooking!.driverAcceptedAt;
      state.activeBooking!.driverAcceptedAt = now;
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.textContaining('Cancel ride ·').hitTestable(),
        findsOneWidget,
      );
      expectVisible(average == null ? 'New' : '4.7');
      expectVisible('Waiting for GPS');
      state.activeBooking!.driverAcceptedAt = acceptedAt;
      await tester.pump(const Duration(seconds: 1));
      // An old initial snapshot must not briefly claim live tracking.
      receive(now.subtract(const Duration(minutes: 3)));
      await tester.pump();
      expectVisible('GPS 3 min ago');
      // A fresh delivery is not evidence of a fresh position, particularly
      // after restoring a trip from a cached/old snapshot before clock sync.
      clockAvailable = false;
      state.driverChanged();
      await tester.pump();
      expectVisible('Last known GPS');
      expect(find.text('Live GPS'), findsNothing);
      now = now.add(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 20));
      expectVisible('Received 20s ago');
      clockAvailable = true;
      state.driverChanged();
      await tester.pump();
      expectVisible('GPS 3 min ago');
      final fix = now;
      receive(fix);
      await tester.pump();
      expectVisible('Live GPS');
      now = now.add(const Duration(seconds: 16));
      await tester.pump(const Duration(seconds: 16));
      expectVisible('GPS 16s ago');
      receive(fix);
      await tester.pump();
      expectVisible('GPS 16s ago');
      state.riderConfirmedPickup = true;
      state.bookingChanged();
      await tester.pump();
      expectVisible(average == null ? 'New' : '4.7');
      expectVisible('GPS 16s ago');
      await tester.tap(find.byType(SheetDragHandle));
      await tester.pumpAndSettle();
      expectVisible(average == null ? 'New' : '4.7');
      expectVisible('GPS 16s ago');
      expect(
        find.text('Waiting for a new location from your driver.'),
        findsOneWidget,
      );
      receive(now);
      await tester.pump();
      expect(find.text('Live GPS'), findsOneWidget);
      expect(
        find.text('Waiting for a new location from your driver.'),
        findsNothing,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(minutes: 14));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('GPS 14 min ago'), findsOneWidget);
      state.clearLiveDriverLocation();
      state.driverChanged();
      await tester.pump();
      expect(find.text('Waiting for GPS'), findsOneWidget);

      // Use a real scroll gesture in the details viewport, not just a finder
      // against a laid-out but clipped child.
      final pickup = find.text(state.activeBooking!.pickupName);
      final destination = find.text(state.activeBooking!.destinationName);
      final share = find.widgetWithText(TextButton, 'Share trip');
      final body = find
          .ancestor(of: destination, matching: find.byType(Scrollable))
          .first;
      for (final target in [share, pickup, destination]) {
        await tester.scrollUntilVisible(target, 64, scrollable: body);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(target).bottom,
          lessThan(
            tester.getRect(find.widgetWithText(OutlinedButton, 'Message')).top,
          ),
        );
      }
      expect(tester.widget<Text>(pickup).maxLines, isNull);
      expect(tester.widget<Text>(destination).maxLines, isNull);
      // A reported arrival replaces the en-route GPS label with the phase;
      // it must never present a missing fix as live.
      rides.phase = 'arrived';
      state.bookingChanged();
      await tester.pump();
      expect(
        find.text('Once you are on board, your driver can start the trip.'),
        findsOneWidget,
      );
      await tester.tap(find.byType(SheetDragHandle));
      await tester.pumpAndSettle();
      expectVisible('Arrived');
      expect(find.text('Live GPS'), findsNothing);
      expectVisible(average == null ? 'New' : '4.7');
      expect(find.text('My driver is here'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('cancellation deadline survives remount and background time', (
    tester,
  ) async {
    final state = DemoState();
    final rides = _LiveRide();
    addTearDown(state.dispose);
    var now = DateTime.utc(2026, 9, 23, 12);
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
        )
        ..status = BookingStatus.approaching
        ..driverAcceptedAt = now.subtract(const Duration(seconds: 40)),
    );
    Widget screen() => ProviderScope(
      overrides: [
        demoStateProvider.overrideWithValue(state),
        liveRideRepositoryProvider.overrideWithValue(rides),
      ],
      child: MaterialApp(home: DriverMatchedScreen(now: () => now)),
    );
    await tester.pumpWidget(screen());
    await tester.pump();
    expect(find.text('Cancel ride · 0:20'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    now = now.add(const Duration(seconds: 10));
    await tester.pumpWidget(screen());
    await tester.pump();
    expect(find.text('Cancel ride · 0:10'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(seconds: 15));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('Cancellation window has expired'), findsOneWidget);
    expect(
      find.widgetWithText(TextButton, 'Cancellation window has expired'),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a pickup charge is shown with how far the driver was', (
    tester,
  ) async {
    final state = DemoState();
    addTearDown(state.dispose);
    final now = DateTime.utc(2026, 10, 8, 12);
    final booking =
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
          )
          ..status = BookingStatus.approaching
          ..driverAcceptedAt = now;
    state.setActiveBooking(booking);
    Widget screen() => ProviderScope(
      overrides: [
        demoStateProvider.overrideWithValue(state),
        liveRideRepositoryProvider.overrideWithValue(_LiveRide()),
      ],
      child: MaterialApp(home: DriverMatchedScreen(now: () => now)),
    );
    await tester.pumpWidget(screen());
    await tester.pump();
    expect(find.textContaining('pickup charge'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    booking
      ..pickupChargeCentavos = 1000
      ..pickupDistanceMeters = 1800;
    await tester.pumpWidget(screen());
    await tester.pump();
    expect(
      find.textContaining('includes ₱10.00 pickup charge, driver 1.8 km away'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'failed cancellation keeps its deadline and permits a safe retry',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final state = DemoState();
      final rides = _LiveRide();
      var now = DateTime.now().toUtc();
      addTearDown(state.dispose);
      state.setDestination(DemoData.places[1]);
      state.liveDriverName = 'SJV T O D A Test Driver with a long name';
      state.liveTodaName = 'Two-phone acceptance test (temporary)';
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
          )
          ..confirm()
          ..beginSearching()
          ..matchDriver(),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(rides),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: DriverMatchedScreen(now: () => now),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      // Contact actions must be entirely visible without expanding or scrolling.
      expect(
        tester
            .widget<DragSheetScaffold>(find.byType(DragSheetScaffold))
            .collapsedHeight,
        360,
      );
      final cancel = tester.getRect(
        find.ancestor(
          of: find.textContaining('Cancel ride ·'),
          matching: find.byType(TextButton),
        ),
      );
      for (final label in ['Message', 'Call']) {
        final bounds = tester.getRect(
          find.widgetWithText(OutlinedButton, label),
        );
        expect(bounds.height, greaterThanOrEqualTo(48));
        expect(bounds.bottom, lessThanOrEqualTo(cancel.top));
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(320));
      }
      expect(find.text('Message').hitTestable(), findsOneWidget);
      expect(find.text('Call').hitTestable(), findsOneWidget);
      for (final error in [Exception('offline'), StateError('rejected')]) {
        await tester.tap(find.textContaining('Cancel ride ·'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel Ride'));
        await tester.pumpAndSettle();
        expect(find.text('Cancelling ride…'), findsOneWidget);
        expect(
          tester
              .widget<TextButton>(
                find.widgetWithText(TextButton, 'Cancelling ride…'),
              )
              .onPressed,
          isNull,
        );
        rides.pending.completeError(error);
        await tester.pumpAndSettle();
        expect(find.textContaining('Cancel ride ·'), findsOneWidget);
        expect(tester.takeException(), isNull);
        // The error snackbar temporarily covers the bottom cancellation button.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
      expect(rides.calls, 2);
      // Confirmation cannot keep an expired cancellation window open.
      await tester.tap(find.textContaining('Cancel ride ·'));
      await tester.pumpAndSettle();
      now = now.add(const Duration(seconds: 65));
      await tester.pump(const Duration(seconds: 65));
      await tester.tap(find.text('Cancel Ride'));
      await tester.pumpAndSettle();
      expect(rides.calls, 2);
      expect(find.text('Cancellation window has expired'), findsOneWidget);
    },
  );

  for (final hasBooking in [true, false]) {
    testWidgets('waiting screen recovers when booking exists: $hasBooking', (
      tester,
    ) async {
      final state = DemoState();
      addTearDown(state.dispose);
      state.setDestination(DemoData.places[1]);
      final booking =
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
            )
            ..confirm()
            ..beginSearching()
            ..matchDriver();
      if (hasBooking) state.setActiveBooking(booking);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const DriverMatchedScreen()),
          GoRoute(
            path: '/trips',
            builder: (_, _) => const Scaffold(body: Text('Trip history')),
          ),
          GoRoute(
            path: '/trip/active',
            builder: (_, _) =>
                const Scaffold(body: Text('Unexpected active ride')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(_LiveRide()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      if (hasBooking) {
        booking.status = BookingStatus.cancelled;
        state.bookingChanged();
      }
      await tester.pumpAndSettle();
      expect(
        find.text(hasBooking ? 'Ride cancelled' : 'No driver on the way'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 65));
      expect(find.text('Unexpected active ride'), findsNothing);
      await tester.tap(find.text('View trips'));
      await tester.pumpAndSettle();
      expect(find.text('Trip history'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a driver cancel tells the rider and offers a new booking', (
    tester,
  ) async {
    final state = DemoState();
    addTearDown(state.dispose);
    final booking =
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
          )
          ..confirm()
          ..beginSearching()
          ..matchDriver()
          ..status = BookingStatus.cancelled;
    state.setActiveBooking(booking);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const DriverMatchedScreen()),
        GoRoute(
          path: '/home',
          builder: (_, _) => const Scaffold(body: Text('Home')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(_DriverCancelledRide()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your driver cancelled'), findsOneWidget);
    await tester.tap(find.text('Book another ride'));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  });
}

class _DriverCancelledRide extends ChangeNotifier
    implements SupabaseRideRepository {
  @override
  Map<String, dynamic>? get activeTrip => {
    'id': 'trip',
    'status': 'cancelled_by_driver',
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LiveRide extends ChangeNotifier implements SupabaseRideRepository {
  String? phase;
  int calls = 0;
  late Completer<void> pending;
  @override
  Future<void> cancelRide() {
    calls++;
    pending = Completer<void>();
    return pending.future;
  }

  @override
  Map<String, dynamic>? get activeTrip =>
      phase == null ? null : {'status': phase};
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
