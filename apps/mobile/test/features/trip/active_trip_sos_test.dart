import 'package:arangcada/core/geo/haversine.dart';
import 'dart:async';
import 'dart:math';

import 'package:arangcada/core/widgets/sos_hold_button.dart';
import 'package:arangcada/demo/demo_simulation.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/ride_time_client.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/features/trip/active_trip_screen.dart';
import 'package:arangcada/features/rating/rating_screen.dart';
import 'package:arangcada/features/booking/driver_matched_screen.dart';
import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/domain/state/driver_trip_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:arangcada/core/widgets/sheet_drag_handle.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// SOS must be reachable without a gesture.
///
/// It was not. Chat, Call and SOS all lived inside the sheet's expanded branch,
/// so a rider had to notice the sheet could be dragged, and then drag it,
/// before they could report an emergency from inside a stranger's vehicle. That
/// is not a safety control; it is a safety control with a puzzle in front of it.
///
/// This asserts the collapsed state specifically, because the expanded state
/// always looked fine and that is exactly why it survived review.
void main() {
  Future<void> holdSos(WidgetTester tester) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('sos-hold-target'))),
    );
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 3100));
    await gesture.up();
  }

  DemoBooking inProgressBooking() =>
      DemoBooking.draft(
          pickupName: 'Calamba Crossing Terminal',
          destinationName: 'Calamba City Hall',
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
        ..beginDriverApproach()
        ..startTrip();

  Widget harness(DemoState state) => ProviderScope(
    overrides: [demoStateProvider.overrideWithValue(state)],
    child: const MaterialApp(home: ActiveTripScreen()),
  );

  // Exercise the real trip screens and their scrolling panels. A thumb
  // travelling within the SOS target must not be mistaken for a panel drag.
  for (final driver in [false, true]) {
    final role = driver ? 'driver card' : 'rider panel';
    Future<DemoState> showTrip(WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = driver
          ? DemoState(
              initialUser: const DemoUser(
                email: 'driver@example.test',
                displayName: 'Driver',
                role: DemoRole.driver,
                phoneVerified: true,
              ),
            )
          : DemoState();
      addTearDown(state.dispose);
      state.setDestination(DemoData.places[1]);
      state.liveTripId = 'fixture-trip';
      if (driver) {
        state.driverTrip.status = DriverTripStatus.inProgress;
        state.liveCommuterName = 'Long Example Passenger Name';
      } else {
        state.setActiveBooking(inProgressBooking());
        state.liveDriverName = 'Long Example Driver Name';
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(null),
            driverScreenAwakeProvider.overrideWithValue((_) async {}),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: driver ? const DriverHomeScreen() : const ActiveTripScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (!driver) {
        // The expanded rider body is scrollable, not just the collapsed peek.
        await tester.tap(find.byType(SheetDragHandle));
        await tester.pumpAndSettle();
      }
      expect(find.byType(Scrollable), findsWidgets);
      expect(
        find.byKey(const Key('sos-hold-target')).hitTestable(),
        findsOneWidget,
      );
      return state;
    }

    final target = find.byKey(const Key('sos-hold-target'));
    final title = driver ? 'Report passenger issue?' : 'Send emergency report?';
    Future<void> dismiss(WidgetTester tester, DemoState state) async {
      expect(find.text(title), findsOneWidget);
      expect(state.demoSafetyAlertRecorded, isFalse);
      final send = find.widgetWithText(FilledButton, 'Record safety report');
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      final cancel = find.text(
        driver ? 'Cancel — back to trip' : 'Cancel — I’m safe',
      );
      await tester.ensureVisible(cancel);
      await tester.pumpAndSettle();
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
      expect(state.demoSafetyAlertRecorded, isFalse);
      await tester.pumpWidget(const SizedBox());
    }

    for (final delta in [
      const Offset(25, 0),
      const Offset(40, 0),
      const Offset(0, 20),
    ]) {
      testWidgets('$role holds through in-bounds movement $delta', (
        tester,
      ) async {
        final state = await showTrip(tester);
        final original = tester.getRect(target);
        final scroll = tester
            .stateList<ScrollableState>(find.byType(Scrollable))
            .map((state) => state.position.pixels)
            .toList();
        final finger = await tester.startGesture(original.center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        for (var i = 0; i < 4; i++) {
          await finger.moveBy(delta / 4);
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.getRect(target), original);
          expect(
            tester
                .stateList<ScrollableState>(find.byType(Scrollable))
                .map((state) => state.position.pixels)
                .toList(),
            scroll,
          );
        }
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(title), findsNothing, reason: 'less than 3 seconds');
        await tester.pump(const Duration(milliseconds: 300));
        await finger.up();
        await tester.pumpAndSettle();
        await dismiss(tester, state);
      });
    }

    for (final cancellation in [
      'exit by one pixel',
      'lift at 2.9s',
      'background',
      'second finger inside',
      'second finger outside',
    ]) {
      testWidgets('$role cancels hold: $cancellation', (tester) async {
        final state = await showTrip(tester);
        final original = tester.getRect(target);
        final finger = await tester.startGesture(original.center, pointer: 1);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 2900));
        expect(find.text(title), findsNothing);
        switch (cancellation) {
          case 'exit by one pixel':
            await finger.moveTo(Offset(original.right + 1, original.center.dy));
            await tester.pump();
            // Re-entering cannot restart the same physical contact.
            await finger.moveTo(original.center);
            await tester.pump(const Duration(seconds: 4));
            await finger.up();
          case 'lift at 2.9s':
            await finger.up();
          case 'background':
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.paused,
            );
            await tester.pump(const Duration(seconds: 4));
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            await tester.pump();
            await finger.up();
          case 'second finger inside':
          case 'second finger outside':
            final second = await tester.startGesture(
              cancellation.endsWith('inside')
                  ? original.center + const Offset(10, 0)
                  : const Offset(10, 10),
              pointer: 2,
            );
            await tester.pump();
            await tester.pump(const Duration(seconds: 4));
            await finger.up();
            // The remaining finger cannot turn into a fresh hold.
            await tester.pump(const Duration(seconds: 4));
            await second.up();
        }
        await tester.pumpAndSettle();
        expect(find.text(title), findsNothing);
        expect(state.demoSafetyAlertRecorded, isFalse);
        // A new, single-finger contact still works after cancellation.
        await holdSos(tester);
        await tester.pumpAndSettle();
        await dismiss(tester, state);
      });
    }

    for (final keyboard in [false, true]) {
      testWidgets('$role accessible activation (keyboard: $keyboard)', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        try {
          final state = await showTrip(tester);
          if (keyboard) {
            Focus.of(tester.element(target)).requestFocus();
            await tester.pump();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            final node = tester.getSemantics(
              find.bySemanticsLabel('SOS, hold for 3 seconds'),
            );
            expect(
              node.getSemanticsData().hasAction(SemanticsAction.tap),
              isTrue,
            );
            node.owner!.performAction(node.id, SemanticsAction.tap);
          }
          await tester.pumpAndSettle();
          await dismiss(tester, state);
        } finally {
          // WidgetTester checks for leaked handles before addTearDown runs.
          semantics.dispose();
        }
      });
    }
  }
  testWidgets('restored ride waits for GPS without inventing a driver marker', (
    tester,
  ) async {
    final state = DemoState(now: tester.binding.clock.now)
      ..setDestination(DemoData.places[1])
      ..setActiveBooking(inProgressBooking())
      ..waitForDriverLocation();
    final rides = _CompletionRepository();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
        ],
        child: const MaterialApp(home: ActiveTripScreen()),
      ),
    );
    await tester.pump(const Duration(seconds: 30));
    expect(rides.arrivalChecks, 0);
    expect(find.text("Waiting for the driver's location"), findsOneWidget);
    expect(find.textContaining("last updated"), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    expect(rides.arrivalChecks, 1);
    state.recordLiveDriverLocation(
      const GeoCoordinate(latitude: 14.2, longitude: 121.1),
      driverId: 'driver-2',
      updatedAt: '2026-10-14T05:33:57Z',
    );
    state.driverChanged();
    await tester.pump(const Duration(seconds: 5));
    expect(find.text("Waiting for the driver's location"), findsNothing);
    expect(rides.arrivalChecks, 1);
    state.clearLiveDriverLocation();
    expect(state.driverLocationSilence, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('driver location age updates and a fresh update hides it', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = DemoState(now: tester.binding.clock.now);
    final rides = _CompletionRepository();
    addTearDown(state.dispose);
    state.setDestination(DemoData.places[1]);
    state.setActiveBooking(inProgressBooking());
    void receive(String version) {
      state.recordLiveDriverLocation(
        const GeoCoordinate(latitude: 14.2, longitude: 121.1),
        driverId: 'driver-1',
        updatedAt: version,
      );
      state.driverChanged();
    }

    receive('2026-10-14T05:33:57Z');
    // Before clock sync, the only reliable age is time since receipt.
    DateTime? server;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
          rideNowProvider.overrideWithValue(() => server),
        ],
        child: const MaterialApp(home: ActiveTripScreen()),
      ),
    );
    await tester.pump();
    expect(find.textContaining("Driver's location last updated"), findsNothing);
    await tester.pump(const Duration(seconds: 15));
    expect(find.textContaining("Driver's location last updated"), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text("Driver's location received 20 s ago"), findsOneWidget);
    server = DateTime.utc(2026, 10, 14, 5, 34, 37);
    await tester.pump(const Duration(seconds: 20));
    expect(
      find.text("Driver's location last updated 40 s ago"),
      findsOneWidget,
    );

    expect(rides.arrivalChecks, 2);
    receive('2026-10-14T05:33:57Z');
    await tester.pump();
    expect(
      find.text("Driver's location last updated 40 s ago"),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 20));
    expect(
      find.text("Driver's location last updated 1 min ago"),
      findsOneWidget,
    );
    server = DateTime.utc(2026, 10, 14, 5, 35, 9);
    receive('2026-10-14T05:35:09Z');
    await tester.pump();
    expect(find.textContaining("Driver's location last updated"), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a fast phone cannot auto-confirm before the live deadline', (
    tester,
  ) async {
    final state = DemoState();
    final rides = _CompletionRepository();
    addTearDown(state.dispose);
    state.setDestination(DemoData.places[1]);
    state.setActiveBooking(inProgressBooking());
    var server = DateTime.now().toUtc().subtract(const Duration(minutes: 1));
    state.completionAvailableAt = server.add(const Duration(seconds: 40));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
          rideNowProvider.overrideWithValue(() => server),
        ],
        child: const MaterialApp(home: ActiveTripScreen()),
      ),
    );
    expect(find.text('At your destination'), findsOneWidget);
    expect(find.textContaining('tap to finish'), findsNothing);
    server = server.add(const Duration(milliseconds: 39900));
    await tester.pump(const Duration(seconds: 1));
    expect(rides.calls, 0);
    state.completionAvailableAt = null;
    state.bookingChanged();
    server = server.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(rides.calls, 0);
    expect(find.textContaining("I've arrived"), findsNothing);
    state.completionAvailableAt = server.add(const Duration(seconds: 2));
    state.bookingChanged();
    server = server.add(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(rides.calls, 1);
    expect(find.text('Finishing your ride…'), findsOneWidget);
    expect(find.byType(SosHoldButton), findsOneWidget);
    state.completionAvailableAt = null;
    state.bookingChanged();
    rides.pending.completeError(Exception('deadline changed'));
    await tester.pump();
    expect(find.textContaining("I've arrived"), findsNothing);
    expect(find.text('On the way'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed live completion remains retryable without another update', (
    tester,
  ) async {
    final state = DemoState();
    final rides = _CompletionRepository();
    addTearDown(state.dispose);
    state.setDestination(DemoData.places[1]);
    state.setActiveBooking(inProgressBooking());
    state.completionAvailableAt = DateTime.now().subtract(
      const Duration(minutes: 1),
    );
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const ActiveTripScreen()),
        GoRoute(
          path: '/rating',
          builder: (_, _) => const Scaffold(body: Text('Rating destination')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    for (final error in [
      Exception('offline'),
      StateError('trip unavailable'),
    ]) {
      await tester.tap(find.textContaining("I've arrived"));
      await tester.pump();
      expect(find.text('Finishing your ride…'), findsOneWidget);
      final calls = rides.calls;
      // Realtime updates while the request is pending must not arm another timer.
      if (calls > 1) state.bookingChanged();
      await tester.pump(const Duration(seconds: 2));
      expect(rides.calls, calls);
      rides.pending.completeError(error);
      await tester.pumpAndSettle();
      expect(find.textContaining("I've arrived"), findsOneWidget);
      expect(find.textContaining('Finishing automatically'), findsNothing);
      expect(find.text('Arrived · tap to finish'), findsOneWidget);
      expect(
        find.textContaining('Check your connection and try again'),
        findsOneWidget,
      );
      expect(state.activeBooking!.status, BookingStatus.inProgress);
      expect(find.text('Rating destination'), findsNothing);
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.textContaining("I've arrived"));
    await tester.pump();
    expect(rides.calls, 3);
    rides.pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Rating destination'), findsOneWidget);
  });

  for (final duringSend in [false, true]) {
    testWidgets('SOS survives trip completion (sending: $duringSend)', (
      tester,
    ) async {
      final state = DemoState();
      final rides = _CompletionRepository();
      final pending = Completer<void>();
      rides.reportPending = pending;
      addTearDown(state.dispose);
      state.setDestination(DemoData.places[1]);
      final booking = inProgressBooking();
      state.setActiveBooking(booking);
      state.liveTripId = 'original-trip';
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const ActiveTripScreen()),
          GoRoute(
            path: '/rating',
            builder: (_, _) => const Scaffold(body: Text('Rating destination')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(rides),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await holdSos(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wrong route'));
      await tester.pump();
      final send = find.text('Send safety report');
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      if (duringSend) {
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(find.text('Sending safety report…'), findsOneWidget);
        expect(rides.safetyReports, ['Wrong route']);
      }
      booking.completeTrip();
      state.liveTripId = null;
      state.bookingChanged();
      await tester.pumpAndSettle();
      expect(find.text('Rating destination'), findsNothing);
      if (duringSend) {
        pending.complete();
        await tester.pumpAndSettle();
        expect(find.text('Administrators notified'), findsOneWidget);
        expect(rides.safetyReports, hasLength(1));
      } else {
        expect(find.text('Wrong route'), findsOneWidget);
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(rides.safetyReports, isEmpty);
        expect(find.text('Safety report not sent'), findsOneWidget);
        expect(find.textContaining('911'), findsOneWidget);
      }
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Rating destination'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final replaceTrip in [false, true]) {
    testWidgets(
      'SOS pauses auto-finish and stays on its original trip (replacement: $replaceTrip)',
      (tester) async {
        final state = DemoState();
        final rides = _CompletionRepository();
        addTearDown(state.dispose);
        state.setDestination(DemoData.places[1]);
        state.setActiveBooking(inProgressBooking());
        state.liveTripId = 'first-trip';
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              demoStateProvider.overrideWithValue(state),
              liveRideRepositoryProvider.overrideWithValue(rides),
            ],
            child: const MaterialApp(home: ActiveTripScreen()),
          ),
        );
        await tester.pump();
        await holdSos(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Wrong route'));
        await tester.pump();
        if (replaceTrip) {
          state.liveTripId = 'second-trip';
          state.setActiveBooking(inProgressBooking());
        } else {
          state.completionAvailableAt = DateTime.now().subtract(
            const Duration(seconds: 2),
          );
        }
        state.bookingChanged();
        await tester.pump(const Duration(seconds: 2));
        expect(rides.calls, 0);
        final send = find.text('Send safety report');
        await tester.ensureVisible(send);
        await tester.pumpAndSettle();
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(rides.safetyReports, replaceTrip ? <String>[] : ['Wrong route']);
        expect(
          find.text(
            replaceTrip ? 'Safety report not sent' : 'Administrators notified',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 2));
        expect(rides.calls, replaceTrip ? 0 : 1);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('driver rating waits for an SOS receipt during trip completion', (
    tester,
  ) async {
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@example.test',
        displayName: 'Example driver',
        role: DemoRole.driver,
      ),
    );
    final rides = _CompletionRepository();
    final pending = Completer<void>();
    rides.reportPending = pending;
    addTearDown(state.dispose);
    state.driverTrip.status = DriverTripStatus.inProgress;
    state.setDestination(DemoData.places[1]);
    state.liveDriverLocation = state.destination!.coordinate;
    state.liveTripId = 'driver-trip';
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const DriverHomeScreen()),
        GoRoute(
          path: '/driver/rating',
          builder: (_, _) => const Scaffold(body: Text('Rate passenger')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
          driverScreenAwakeProvider.overrideWithValue((_) async {}),
          chatRepositoryProvider.overrideWith(
            (ref) => ref.read(localChatRepositoryProvider),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Complete Trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Complete Trip'));
    await tester.pump();
    expect(rides.calls, 1);
    await holdSos(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unsafe passenger behavior'));
    await tester.pump();
    final send = find.text('Send safety report');
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(rides.safetyReports, ['Unsafe passenger behavior']);
    rides.pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Sending safety report…'), findsOneWidget);
    expect(find.text('Rate passenger'), findsNothing);
    pending.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Rate passenger'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('SOS, Chat and Call are reachable without expanding the sheet', (
    tester,
  ) async {
    final state = DemoState();
    addTearDown(state.dispose);
    // The screen draws a route to state.destination and dereferences it, so a
    // booking alone is not enough to render.
    state.setDestination(DemoData.places[1]);
    state.setActiveBooking(inProgressBooking());

    await tester.pumpWidget(harness(state));
    await tester.pump();

    // No drag, no tap on the handle. This is the sheet as it first appears.
    expect(
      find.byType(SosHoldButton),
      findsOneWidget,
      reason:
          'SOS behind a drag gesture is unreachable at the moment it is needed',
    );
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
  });

  for (final scale in [1.3, 2.0]) {
    testWidgets(
      'both SOS actions stay hittable in the collapsed live ride at ${scale}x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final state = DemoState();
        final rides = _CompletionRepository();
        addTearDown(state.dispose);
        state.setDestination(DemoData.places[1]);
        state.setActiveBooking(inProgressBooking());
        state.liveTripId = 'sample-trip';
        state.liveDriverName = 'Long Example Driver Name for Layout';
        state.liveTodaName = 'Long Example Transport Association Name';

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
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const ActiveTripScreen(),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(SosHoldButton).hitTestable(), findsOneWidget);
        final hold = find.byKey(const Key('sos-hold-target'));
        expect(hold.hitTestable(), findsOneWidget);
        await holdSos(tester);
        await tester.pumpAndSettle();
        expect(find.text('Send emergency report?'), findsOneWidget);
        expect(rides.safetyReports, isEmpty);
        final reason = find.text('Wrong route');
        await tester.ensureVisible(reason);
        await tester.pumpAndSettle();
        expect(reason.hitTestable(), findsOneWidget);
        await tester.tap(reason);
        await tester.pump();
        final submit = find.text('Send safety report');
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        expect(submit.hitTestable(), findsOneWidget);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(rides.safetyReports, ['Wrong route']);
        expect(find.text('Administrators notified'), findsOneWidget);
      },
    );

    testWidgets(
      'driver in-trip alternative reaches the demo report flow at ${scale}x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final state = DemoState(
          initialUser: const DemoUser(
            email: 'example@example.com',
            displayName: 'Example driver',
            role: DemoRole.driver,
            phoneVerified: true,
          ),
        );
        addTearDown(state.dispose);
        state.driverTrip.status = DriverTripStatus.inProgress;
        state.setDestination(DemoData.places[1]);
        state.liveTripId = 'sample-trip';
        state.liveCommuterName = 'Long Example Passenger Name';

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              demoStateProvider.overrideWithValue(state),
              liveRideRepositoryProvider.overrideWithValue(null),
              driverScreenAwakeProvider.overrideWithValue((_) async {}),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const DriverHomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sos-hold-target')).hitTestable(),
          findsOneWidget,
        );
        await holdSos(tester);
        await tester.pumpAndSettle();
        expect(find.text('Report passenger issue?'), findsOneWidget);
        expect(state.demoSafetyAlertRecorded, isFalse);
        final reason = find.text('Unsafe passenger behavior');
        await tester.ensureVisible(reason);
        await tester.pumpAndSettle();
        expect(reason.hitTestable(), findsOneWidget);
        await tester.tap(reason);
        await tester.pump();
        final submit = find.text('Record safety report');
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        expect(submit.hitTestable(), findsOneWidget);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(state.demoSafetyAlertRecorded, isTrue);
        expect(find.text('Safety report recorded'), findsOneWidget);
      },
    );
  }

  for (final (page, status) in <(Widget, String)>[
    (const RatingScreen(), 'completed'),
    (const ActiveTripScreen(), 'cancelled_by_rider'),
    (const DriverMatchedScreen(), 'cancelled_by_driver'),
  ]) {
    testWidgets('commuter can report after $status on ${page.runtimeType}', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 29);
      final state = DemoState(
        initialUser: const DemoUser(
          email: 'rider@example.test',
          displayName: 'Rider',
          role: DemoRole.commuter,
        ),
      );
      final rides = _CompletionRepository();
      addTearDown(state.dispose);
      addTearDown(rides.dispose);
      rides.trips = [
        {
          'id': 'original',
          'driver_id': 'd',
          'rider_id': 'r',
          'status': status,
          'ended_at': now.toIso8601String(),
        },
      ];
      final booking = inProgressBooking()
        ..status = status == 'completed'
            ? BookingStatus.completed
            : BookingStatus.cancelled;
      state.setActiveBooking(booking);
      state.liveTripId = 'original';
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(rides),
            rideNowProvider.overrideWithValue(() => now),
          ],
          child: MaterialApp(home: page),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SosHoldButton).hitTestable(), findsOneWidget);
      await holdSos(tester);
      await tester.pumpAndSettle();
      expect(find.text('Send emergency report?'), findsOneWidget);
      await tester.tap(find.text('Wrong route'));
      await tester.pump();
      final send = find.text('Send safety report');
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      state.liveTripId = null;
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(rides.safetyReports, ['Wrong route']);
      expect(find.text('Administrators notified'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final useBack in [false, true]) {
    testWidgets('cancelled trip exits safely (system back: $useBack)', (
      tester,
    ) async {
      final state = DemoState();
      final rides = _CompletionRepository();
      addTearDown(state.dispose);
      state.setDestination(DemoData.places[1]);
      final booking = inProgressBooking();
      state.setActiveBooking(booking);
      state.completionAvailableAt = DateTime.now().subtract(
        const Duration(minutes: 1),
      );
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const ActiveTripScreen()),
          GoRoute(
            path: '/trips',
            builder: (_, _) => const Scaffold(body: Text('Trip history')),
          ),
          GoRoute(
            path: '/rating',
            builder: (_, _) => const Scaffold(body: Text('Unexpected rating')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(rides),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      if (useBack) {
        await tester.tap(find.textContaining("I've arrived"));
        await tester.pump();
      }
      booking.status = BookingStatus.cancelled;
      state.bookingChanged();
      await tester.pumpAndSettle();
      if (useBack) {
        rides.pending.complete();
        await tester.pumpAndSettle();
      }
      expect(find.text('Trip cancelled'), findsOneWidget);
      expect(find.textContaining("I've arrived"), findsNothing);
      await tester.pump(const Duration(seconds: 65));
      expect(rides.calls, useBack ? 1 : 0);
      if (useBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text('View trips'));
      }
      await tester.pumpAndSettle();
      expect(find.text('Trip history'), findsOneWidget);
      expect(find.text('Leave active trip screen?'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the fare detail stays behind the expand, unlike the controls', (
    tester,
  ) async {
    final state = DemoState();
    addTearDown(state.dispose);
    // The screen draws a route to state.destination and dereferences it, so a
    // booking alone is not enough to render.
    state.setDestination(DemoData.places[1]);
    state.setActiveBooking(inProgressBooking());

    await tester.pumpWidget(harness(state));
    await tester.pump();

    // The split is deliberate: urgent controls always, reading matter on
    // demand. If this ever finds the fare line collapsed, the peek has grown
    // back into a second full screen and the distinction has been lost.
    expect(
      find.textContaining('fare locked'),
      findsNothing,
      reason: 'detail belongs in the expanded state, not the peek',
    );
  });

  testWidgets('the finish button is reachable on arrival without expanding', (
    tester,
  ) async {
    // The sheet used to throw itself open the moment the ride ended, because
    // the finish button lived in the expanded branch and something had to
    // reveal it. The owner disliked a panel moving under their thumb, so the
    // button moved out instead. This asserts the button is reachable WITHOUT
    // that shove -- if it ever returns to the expanded branch, the temptation
    // to re-add the auto-expand comes back with it.
    final state = DemoState();
    addTearDown(state.dispose);
    state.setDestination(DemoData.places[1]);
    state.setActiveBooking(inProgressBooking());

    // A simulation that reaches the destination almost immediately, so the
    // arrival state can be observed without a real 10-second trip.
    final simulation = DemoSimulationService(
      durations: const DemoSimulationDurations(
        tripMin: Duration(milliseconds: 5),
        tripMax: Duration(milliseconds: 5),
      ),
      random: Random(3),
    );
    addTearDown(simulation.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          demoSimulationServiceProvider.overrideWithValue(simulation),
        ],
        child: const MaterialApp(home: ActiveTripScreen()),
      ),
    );
    await tester.pump();

    // Not arrived yet: the finish button has nothing to finish.
    expect(find.textContaining("I've arrived"), findsNothing);

    await tester.pump(const Duration(milliseconds: 40));

    expect(
      find.textContaining("I've arrived"),
      findsOneWidget,
      reason: 'arrival must surface the finish button in the collapsed sheet',
    );

    // It takes the slot Chat and Call had rather than being appended, so the
    // peek does not grow into a four-button stack at the moment the rider is
    // paying and getting out.
    expect(find.text('Chat'), findsNothing);
    expect(find.text('Call'), findsNothing);

    // SOS outlives arrival. The rider is still at the vehicle while they pay,
    // and "SOS starts where the ride does" must not be read as "and ends the
    // instant the wheels stop".
    expect(
      find.byType(SosHoldButton),
      findsOneWidget,
      reason: 'the safety control must not disappear on arrival',
    );
  });
}

class _CompletionRepository extends ChangeNotifier
    implements SupabaseRideRepository {
  @override
  List<Map<String, dynamic>> trips = [];
  @override
  Map<String, dynamic>? get activeTrip => trips.firstOrNull;
  final safetyReports = <String>[];
  Completer<void>? reportPending;

  @override
  Future<void> createSafetyReport(
    String reason, {
    required String tripId,
    bool retry = false,
  }) async {
    safetyReports.add(reason);
    await reportPending?.future;
  }

  @override
  Future<void> checkRiderDestinationArrival() async => arrivalChecks++;

  int arrivalChecks = 0;

  int calls = 0;
  late Completer<void> pending;

  @override
  Future<void> completeTrip() {
    calls++;
    pending = Completer<void>();
    return pending.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
