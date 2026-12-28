import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/config/app_config.dart';
import 'package:arangcada/core/widgets/map/live_map_view.dart';
import 'package:arangcada/core/widgets/sheet_drag_handle.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/ride_time_client.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/features/booking/driver_matched_screen.dart';
import 'package:arangcada/features/trip/active_trip_screen.dart';
import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart' show OneSequenceGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;

class _SilentStyleMap implements ml.MapLibrePlatform {
  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    ml.OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) => const SizedBox.expand();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LiveRide implements SupabaseRideRepository {
  int confirmCalls = 0;
  int stopCalls = 0;

  @override
  Map<String, dynamic>? get activeTrip => null;

  @override
  Future<void> confirmDriverHere() async => confirmCalls++;

  @override
  Future<void> requestStopHere() async => stopCalls++;

  int keepRidingCalls = 0;
  @override
  Future<void> cancelStopRequest() async => keepRidingCalls++;

  @override
  Future<void> checkRiderDestinationArrival() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DemoBooking _booking(BookingStatus status) {
  final booking = DemoBooking.draft(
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
  );
  return booking
    ..status = status
    ..driverAcceptedAt = DateTime.now().toUtc();
}

Future<(_LiveRide, DemoState)> _pump(
  WidgetTester tester,
  Widget screen,
  BookingStatus status, {
  bool live = true,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final state = DemoState();
  final rides = _LiveRide();
  addTearDown(state.dispose);
  state.setDestination(DemoData.places[1]);
  state.setActiveBooking(_booking(status));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        demoStateProvider.overrideWithValue(state),
        if (live) liveRideRepositoryProvider.overrideWithValue(rides),
      ],
      child: MaterialApp(home: screen),
    ),
  );
  await tester.pump();
  return (rides, state);
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Fredoka',
    )..addFont(rootBundle.load('assets/fonts/Fredoka-Variable.ttf'))).load();
  });

  for (final active in [false, true]) {
    testWidgets(
      'rider map failure remains visible above the sheet, active=$active',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final original = ml.MapLibrePlatform.createInstance;
        ml.MapLibrePlatform.createInstance = () => _SilentStyleMap();
        addTearDown(() => ml.MapLibrePlatform.createInstance = original);
        final state = DemoState(now: tester.binding.clock.now)
          ..setDestination(DemoData.places[1])
          ..setActiveBooking(
            _booking(
              active ? BookingStatus.inProgress : BookingStatus.approaching,
            ),
          )
          ..waitForDriverLocation();
        addTearDown(state.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              demoStateProvider.overrideWithValue(state),
              liveRideRepositoryProvider.overrideWithValue(_LiveRide()),
              rideNowProvider.overrideWithValue(tester.binding.clock.now),
            ],
            child: MaterialApp(
              theme: AppTheme.current,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2),
                  padding: const EdgeInsets.only(top: 24, bottom: 48),
                ),
                child: child!,
              ),
              home: active
                  ? const ActiveTripScreen()
                  : const DriverMatchedScreen(),
            ),
          ),
        );
        final handle = find.byType(SheetDragHandle);
        final recenter = find.byTooltip(active ? 'Center route' : 'Center map');
        if (!active && AppConfig.isMapTilerConfigured) {
          // MapLibre centers a single point on the canvas. Both the marker
          // and the data credit must land in the uncovered part at pickup.
          final credit = tester.getRect(find.byType(MapAttribution));
          final center = tester.getCenter(find.byType(ml.MapLibreMap));
          expect(credit.bottom, lessThan(tester.getRect(handle).top));
          expect(center.dy + 13, lessThan(credit.top));
          expect(center.dy - 13, greaterThan(24));
          expect(find.textContaining('Driver en route'), findsNothing);
        }
        await tester.pump(const Duration(seconds: 20));
        final map = find.text('Map unavailable');
        expect(map.hitTestable(), findsOneWidget);
        expect(recenter, findsNothing);
        expect(find.textContaining('MapTiler'), findsNothing);
        expect(
          tester.getRect(map).bottom,
          lessThan(tester.getRect(handle).top),
        );
        if (!active) {
          expect(
            tester.getRect(find.textContaining('Driver en route')).bottom,
            lessThan(
              tester
                  .getRect(find.widgetWithText(OutlinedButton, 'Message'))
                  .top,
            ),
          );
          final gps = find.text('Waiting for GPS');
          expect(gps.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(gps).bottom,
            lessThan(
              tester
                  .getRect(find.widgetWithText(OutlinedButton, 'Message'))
                  .top,
            ),
          );
        }
        void expectContacts() {
          for (final label in ['Chat', 'Call']) {
            expect(find.text(label).hitTestable(), findsOneWidget);
            expect(
              tester.getRect(find.text(label)).bottom,
              lessThan(
                tester
                    .getRect(find.byKey(const Key('sos-open-without-hold')))
                    .top,
              ),
            );
          }
        }

        if (active) {
          expectContacts();
          expect(find.byTooltip('Back').hitTestable(), findsOneWidget);
          expect(find.text('Waiting for GPS').hitTestable(), findsOneWidget);
          expect(
            find.byKey(const Key('sos-open-without-hold')).hitTestable(),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('sos-hold-target')).hitTestable(),
            findsOneWidget,
          );
        }
        if (AppConfig.isMapTilerConfigured) {
          final retry = find.byTooltip('Retry map');
          expect(retry.hitTestable(), findsOneWidget);
          await tester.tap(retry);
          await tester.pump();
          expect(retry, findsNothing);
          expect(recenter.hitTestable(), findsOneWidget);
          if (active) expectContacts();
          await tester.pump(const Duration(seconds: 16));
          expect(retry.hitTestable(), findsOneWidget);
          expect(recenter, findsNothing);
        } else {
          expect(find.byTooltip('Retry map'), findsNothing);
        }
        if (active) {
          final now = tester.binding.clock.now();
          state.recordLiveDriverLocation(
            state.pickup.coordinate,
            driverId: 'driver',
            updatedAt: now
                .subtract(const Duration(minutes: 14))
                .toUtc()
                .toIso8601String(),
          );
          state.driverChanged();
          await tester.pump();
          expect(find.text('GPS 14 min ago').hitTestable(), findsOneWidget);
          await tester.tap(handle);
          // The expanded route includes an indeterminate progress bar.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(
            find
                .text("Driver's location last updated 14 min ago")
                .hitTestable(),
            findsOneWidget,
          );
          final stop = find.text('Get off early');
          await tester.scrollUntilVisible(
            stop,
            64,
            scrollable: find
                .ancestor(of: stop, matching: find.byType(Scrollable))
                .first,
          );
          await tester.pump(const Duration(milliseconds: 500));
          expect(stop.hitTestable(), findsOneWidget);
          await tester.tap(handle);
          await tester.pumpAndSettle();
          state.completionAvailableAt = tester.binding.clock.now().add(
            const Duration(seconds: 40),
          );
          state.bookingChanged();
          await tester.pump();
          expect(find.text('Finish ride').hitTestable(), findsOneWidget);
          expect(find.text('Finishes in 40s').hitTestable(), findsOneWidget);
          expect(
            find.byKey(const Key('sos-hold-target')).hitTestable(),
            findsOneWidget,
          );
        }
        await tester.pumpWidget(const SizedBox());
      },
      skip: AppConfig.isGoogleMapsConfigured,
    );
  }

  testWidgets('"My driver is here" asks first, then tells the server once', (
    tester,
  ) async {
    final (rides, state) = await _pump(
      tester,
      DriverMatchedScreen(now: () => DateTime.now().toUtc()),
      BookingStatus.approaching,
    );

    await tester.tap(find.text('My driver is here'));
    await tester.pumpAndSettle();
    expect(find.text('Is your driver here?'), findsOneWidget);
    await tester.tap(find.text('Not yet'));
    await tester.pumpAndSettle();
    expect(rides.confirmCalls, 0);

    await tester.tap(find.text('My driver is here'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes, they are here'));
    await tester.pumpAndSettle();
    expect(rides.confirmCalls, 1);

    state.riderConfirmedPickup = true;
    state.bookingChanged();
    await tester.pump();
    final done = find.widgetWithText(
      OutlinedButton,
      'You confirmed your driver is here',
    );
    expect(tester.widget<OutlinedButton>(done).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('demo waits have no "My driver is here"', (tester) async {
    await _pump(
      tester,
      DriverMatchedScreen(now: () => DateTime.now().toUtc()),
      BookingStatus.approaching,
      live: false,
    );
    expect(find.text('My driver is here'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    '"Get off early" asks first, tells the server once, and can be taken back',
    (tester) async {
      final (rides, state) = await _pump(
        tester,
        const ActiveTripScreen(),
        BookingStatus.inProgress,
      );

      await tester.tap(find.text('Get off early'));
      await tester.pumpAndSettle();
      expect(find.text('Get off early?'), findsOneWidget);
      await tester.tap(find.text('Keep riding'));
      await tester.pumpAndSettle();
      expect(rides.stopCalls, 0);

      await tester.tap(find.text('Get off early'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Get off early'));
      await tester.pumpAndSettle();
      expect(rides.stopCalls, 1);

      state.riderRequestedStop = true;
      state.bookingChanged();
      await tester.pump();
      expect(find.text('Get off early'), findsNothing);
      expect(
        find.text(
          'You asked to get off early. Your driver will end the trip where it '
          'is safe to stop.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Keep riding'));
      await tester.pump();
      expect(rides.keepRidingCalls, 1);
      state.riderRequestedStop = false;
      state.bookingChanged();
      await tester.pump();
      expect(find.text('Get off early'), findsOneWidget);
      expect(find.text('Keep riding'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('demo trips have no "Get off early"', (tester) async {
    await _pump(
      tester,
      const ActiveTripScreen(),
      BookingStatus.inProgress,
      live: false,
    );
    expect(find.text('Get off early'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
