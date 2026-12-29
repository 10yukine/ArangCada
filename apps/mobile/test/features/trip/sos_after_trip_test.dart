import 'dart:async';

import 'package:arangcada/core/widgets/sos_hold_button.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/ride_time_client.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/data/repositories/notifications_repository.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/domain/models/app_notification.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/features/rating/rating_screen.dart';
import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:arangcada/domain/models/ended_trip.dart';
import 'package:arangcada/features/trip/after_trip_sos.dart';
import 'package:arangcada/domain/state/driver_trip_state_machine.dart';
import 'package:arangcada/features/rating/driver_rating_screen.dart';
import 'package:arangcada/features/trip/trip_safety_report.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

class _EmptyNotifications implements NotificationsRepository {
  @override
  List<AppNotificationRecord> history() => const [];
  @override
  Future<void> markRead(String id) async {}
}

class _Rides extends ChangeNotifier implements SupabaseRideRepository {
  @override
  List<Map<String, dynamic>> trips = [];
  @override
  bool get heartbeatStale => false;
  @override
  Future<LocationFix> readDriverFix({bool automatic = false}) async =>
      throw const LocationFailure(LocationFailureReason.timeout, 'No fix');
  @override
  Map<String, dynamic>? get activeTrip => trips.firstOrNull;
  int attempts = 0;
  final sent = <(String, bool)>[];
  Future<void> Function()? submit;
  @override
  Future<void> createSafetyReport(
    String reason, {
    required String tripId,
    bool retry = false,
  }) async {
    attempts++;
    sent.add((tripId, retry));
    await submit?.call();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late DemoState state;
  late _Rides rides;
  late GoRouter router;
  final ended = DateTime.utc(2026, 12, 29, 13);
  late DateTime now;
  setUp(() {
    now = ended.add(const Duration(minutes: 9, seconds: 59));
    state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@example.test',
        displayName: 'Driver',
        role: DemoRole.driver,
      ),
    );
    state.liveTripId = 'original';
    state.driverTrip.status = DriverTripStatus.inProgress;
    rides = _Rides();
    addTearDown(state.dispose);
    addTearDown(rides.dispose);
  });

  Future<void> pump(WidgetTester tester, {Widget? page}) async {
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) =>
              page ??
              Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => TextButton(
                    onPressed: () =>
                        showTripSafetyReport(context, ref, driver: true),
                    child: const Text('Open'),
                  ),
                ),
              ),
        ),
        GoRoute(
          path: '/next',
          builder: (_, _) => const Scaffold(body: Text('Next page')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          notificationsRepositoryProvider.overrideWithValue(
            _EmptyNotifications(),
          ),
          liveRideRepositoryProvider.overrideWithValue(rides),
          rideNowProvider.overrideWithValue(() => now),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refusing to pay fare'));
    await tester.pump();
    final send = find.text('Send safety report');
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
  }

  testWidgets('retry reaches original trip after completion cleared live id', (
    tester,
  ) async {
    rides.submit = () async => throw TimeoutException('reply lost');
    await pump(tester);
    await submit(tester);
    expect(find.text('Delivery not confirmed'), findsOneWidget);
    state.liveTripId = null;
    state.driverTrip.status = DriverTripStatus.completed;
    rides.submit = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(rides.attempts, 2);
    expect(rides.sent, [('original', false), ('original', true)]);
    expect(find.text('Administrators notified'), findsOneWidget);
  });
  for (final code in ['22023', '42501']) {
    testWidgets('definite refusal $code says not sent and offers no retry', (
      tester,
    ) async {
      rides.submit = () async =>
          throw PostgrestException(message: 'internal', code: code);
      await pump(tester);
      await submit(tester);
      expect(find.text('Safety report not sent'), findsOneWidget);
      expect(find.textContaining('911'), findsOneWidget);
      expect(find.textContaining('internal'), findsNothing);
      expect(find.text('Try again'), findsNothing);
    });
  }
  testWidgets('root shows the outcome after a route replacement during send', (
    tester,
  ) async {
    final pending = Completer<void>();
    rides.submit = () => pending.future;
    await pump(tester);
    await submit(tester);
    expect(find.text('Sending safety report…'), findsOneWidget);
    router.go('/next');
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Next page'), findsOneWidget);
    expect(find.textContaining('Administrators notified'), findsOneWidget);
    expect(rides.attempts, 1);
  });
  Map<String, dynamic> row(String status) => {
    'id': 'original',
    'driver_id': 'd',
    'rider_id': 'r',
    'status': status,
    'ended_at': ended.toIso8601String(),
  };

  test('only server-stamped, assigned eligible ends open a window', () {
    for (final status in [
      'completed',
      'cancelled_by_rider',
      'cancelled_by_driver',
    ]) {
      final trip = EndedTrip.fromRow(row(status))!;
      expect(trip.isOpen(null), isFalse);
      expect(
        trip.isOpen(ended.subtract(const Duration(milliseconds: 1))),
        isFalse,
      );
      expect(trip.isOpen(ended), isTrue);
      expect(trip.isOpen(now), isTrue);
      expect(trip.isOpen(ended.add(const Duration(minutes: 10))), isFalse);
    }
    for (final status in [
      'no_driver_available',
      'driver_assigned',
      'in_progress',
      'unknown',
    ]) {
      expect(EndedTrip.fromRow(row(status)), isNull);
    }
    for (final invalid in <Map<String, dynamic>>[
      row('completed')
        ..remove('ended_at')
        ..['updated_at'] = now.toIso8601String(),
      row('cancelled_by_rider')..['driver_id'] = null,
      row('completed')..['ended_at'] = 'invalid',
      row('completed')..['ended_at'] = null,
      row('cancelled_by_driver')..['rider_id'] = null,
    ]) {
      expect(EndedTrip.fromRow(invalid), isNull);
    }
  });

  Future<void> openEnded(WidgetTester tester) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('sos-hold-target'))),
    );
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 3100));
    await gesture.up();
    await tester.pumpAndSettle();
    final reason = find.text('Other emergency');
    await tester.ensureVisible(reason);
    await tester.pumpAndSettle();
    await tester.tap(reason);
    await tester.pump();
    await tester.ensureVisible(find.text('Send safety report'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'pinned after-trip retry can recover a lost reply past the deadline',
    (tester) async {
      state.liveTripId = null;
      rides.trips = [row('cancelled_by_driver')];
      rides.submit = () async => throw TimeoutException('lost');
      await pump(
        tester,
        page: const Scaffold(body: AfterTripSos(driver: true, home: true)),
      );
      await openEnded(tester);
      state.liveTripId = 'new ride';
      await tester.tap(find.text('Send safety report'));
      await tester.pumpAndSettle();
      now = ended.add(const Duration(minutes: 11));
      await tester.pump(const Duration(seconds: 2));
      rides.submit = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(rides.sent, [('original', false), ('original', true)]);
      expect(find.text('Administrators notified'), findsOneWidget);
    },
  );
  testWidgets(
    'an old server can refuse the post-trip report with a clear fallback',
    (tester) async {
      state.driverTrip.status = DriverTripStatus.completed;
      state.liveTripId = null;
      rides.trips = [row('completed')];
      rides.submit = () async =>
          throw const PostgrestException(message: 'closed', code: '22023');
      await pump(tester, page: const DriverRatingScreen());
      await openEnded(tester);
      await tester.tap(find.text('Send safety report'));
      await tester.pumpAndSettle();
      expect(rides.sent, [('original', false)]);
      expect(find.text('Safety report not sent'), findsOneWidget);
      expect(find.textContaining('911'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    },
  );
  // The app's ten-minute display is only an eligibility hint. A newly
  // shortened/disabled server window can reject the still-visible report.
  for (final driver in [false, true]) {
    for (final code in ['22023', '42501']) {
      testWidgets(
        'M4 ${driver ? 'driver' : 'rider'} after-trip server refusal $code is not sent',
        (tester) async {
          now = ended.add(const Duration(minutes: 5));
          state.driverTrip.status = DriverTripStatus.completed;
          if (!driver) {
            state.setCurrentUser(
              const DemoUser(
                email: 'rider@example.test',
                displayName: 'Rider',
                role: DemoRole.commuter,
              ),
            );
            state.setActiveBooking(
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
              )..status = BookingStatus.completed,
            );
          }
          state.liveTripId = 'original';
          rides.trips = [row('completed')];
          await pump(
            tester,
            page: driver ? const DriverRatingScreen() : const RatingScreen(),
          );
          final target = find.byKey(const Key('sos-hold-target'));
          expect(target.hitTestable(), findsOneWidget);
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(rides.attempts, 0);
          expect(find.text('Send safety report'), findsNothing);
          await openEnded(tester);
          expect(rides.attempts, 0);
          // Server policy changed after choices became visible. The trusted
          // app clock remains within its fixed ten-minute window.
          rides.submit = () async => throw PostgrestException(
            message: 'server window closed',
            code: code,
          );
          await tester.tap(find.text('Send safety report'));
          await tester.pumpAndSettle();
          expect(rides.sent, [('original', false)]);
          expect(find.text('Safety report not sent'), findsOneWidget);
          expect(
            find.textContaining('If you are in danger now, call 911.'),
            findsOneWidget,
          );
          expect(find.text('Administrators notified'), findsNothing);
          expect(find.text('Delivery not confirmed'), findsNothing);
          expect(find.text('Try again'), findsNothing);
          expect(find.textContaining('server window closed'), findsNothing);
          await tester.pump(const Duration(seconds: 5));
          expect(rides.attempts, 1);
          expect(state.demoSafetyAlertRecorded, isFalse);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  testWidgets('deadline reached with reasons open blocks a new submission', (
    tester,
  ) async {
    state.driverTrip.status = DriverTripStatus.completed;
    rides.trips = [row('completed')];
    await pump(tester, page: const DriverRatingScreen());
    await openEnded(tester);
    now = ended.add(const Duration(minutes: 10));
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Send safety report'));
    await tester.pumpAndSettle();
    expect(rides.sent, isEmpty);
    expect(find.text('Safety report not sent'), findsOneWidget);
  });
  testWidgets(
    'returning from sleep respects server time even before a timer ticks',
    (tester) async {
      state.liveTripId = null;
      rides.trips = [row('cancelled_by_rider')];
      await pump(
        tester,
        page: const Scaffold(body: AfterTripSos(driver: true, home: true)),
      );
      expect(find.byType(SosHoldButton), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = ended.add(const Duration(minutes: 12));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byType(SosHoldButton), findsNothing);
    },
  );
  testWidgets('a replaced reason sheet explains nothing was submitted', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    router.go('/next');
    await tester.pumpAndSettle();
    expect(find.textContaining('Safety report not sent'), findsOneWidget);
    expect(rides.sent, isEmpty);
  });
  testWidgets('a new account cannot inherit the previous receipt', (
    tester,
  ) async {
    final pending = Completer<void>();
    rides.submit = () => pending.future;
    await pump(tester);
    await submit(tester);
    router.go('/next');
    await tester.pumpAndSettle();
    state.setCurrentUser(
      const DemoUser(
        email: 'other@example.test',
        displayName: 'Other',
        role: DemoRole.driver,
      ),
    );
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Administrators notified'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });
  testWidgets(
    'a fractional server clock lag cannot hide SOS for the whole ride window',
    (tester) async {
      state.driverTrip.status = DriverTripStatus.completed;
      rides.trips = [row('completed')];
      const lag = Duration(milliseconds: 800);
      now = ended.subtract(lag);
      await pump(tester, page: const DriverRatingScreen());
      expect(find.byType(SosHoldButton), findsNothing);
      now = ended;
      await tester.pump(lag);
      expect(find.byType(SosHoldButton), findsOneWidget);
      now = ended.add(const Duration(minutes: 10));
      await tester.pump(const Duration(minutes: 10));
      expect(find.byType(SosHoldButton), findsNothing);
    },
  );
  testWidgets('driver rating shows SOS until exactly ten server minutes', (
    tester,
  ) async {
    state.driverTrip.status = DriverTripStatus.completed;
    rides.trips = [row('completed')];
    await pump(tester, page: const DriverRatingScreen());
    expect(find.byType(SosHoldButton), findsOneWidget);
    now = ended.add(const Duration(minutes: 10));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SosHoldButton), findsNothing);
  });
  testWidgets('ordinary touch has no separate instant SOS shortcut', (
    tester,
  ) async {
    var opens = 0;
    await pump(
      tester,
      page: Scaffold(
        body: SosHoldButton(
          onCompleted: () {
            opens++;
          },
        ),
      ),
    );
    expect(find.byKey(const Key('sos-open-without-hold')), findsNothing);
    await tester.tap(find.byKey(const Key('sos-hold-target')));
    await tester.pumpAndSettle();
    expect(opens, 0);
  });

  testWidgets(
    'driver dashboard keeps the newest assigned cancellation after clearing the active ID',
    (tester) async {
      state.liveTripId = null;
      state.driverTrip.status = DriverTripStatus.offline;

      rides.trips = [
        row('completed')
          ..['id'] = 'older'
          ..['ended_at'] = ended
              .subtract(const Duration(seconds: 12))
              .toIso8601String(),
        row('cancelled_by_rider'),
      ];
      now = ended.add(const Duration(minutes: 1));
      await pump(tester, page: const DriverHomeScreen());
      expect(find.text('SOS for your cancelled ride'), findsOneWidget);
      await openEnded(tester);
      await tester.tap(find.text('Send safety report'));
      await tester.pumpAndSettle();
      expect(rides.sent, [('original', false)]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a stale rating page never takes an unrelated recent trip', (
    tester,
  ) async {
    state.driverTrip.status = DriverTripStatus.completed;
    rides.trips = [row('completed')..['id'] = 'different'];
    await pump(tester, page: const DriverRatingScreen());
    expect(find.byType(SosHoldButton), findsNothing);
  });
  testWidgets('unknown server failures stay uncertain, with explicit retry', (
    tester,
  ) async {
    rides.submit = () async =>
        throw const PostgrestException(message: 'internal', code: '504');
    await pump(tester);
    await submit(tester);
    expect(find.text('Delivery not confirmed'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(rides.attempts, 1);
  });
  testWidgets(
    'forced sign-out keeps a generic receipt until another account enters',
    (tester) async {
      final pending = Completer<void>();
      rides.submit = () => pending.future;
      await pump(tester);
      await submit(tester);
      state.reset();
      router.go('/next');
      await tester.pumpAndSettle();
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Administrators notified'), findsOneWidget);
      state.setCurrentUser(
        const DemoUser(
          email: 'other@example.test',
          displayName: 'Other',
          role: DemoRole.driver,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Administrators notified'), findsNothing);
    },
  );

  testWidgets(
    'a report begun during the ride can finish with a matching server end',
    (tester) async {
      await pump(tester);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Refusing to pay fare'));
      await tester.pump();
      rides.trips = [row('completed')];
      state.driverTrip.status = DriverTripStatus.completed;
      state.liveTripId = null;
      final send = find.text('Send safety report');
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(rides.sent, [('original', false)]);
      expect(find.text('Administrators notified'), findsOneWidget);
    },
  );
}
