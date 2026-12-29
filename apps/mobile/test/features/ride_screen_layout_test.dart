import 'package:arangcada/app/theme/app_dimensions.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/core/widgets/arang_ui.dart';
import 'package:arangcada/core/widgets/drag_sheet_scaffold.dart';
import 'package:arangcada/core/widgets/map/live_map_view.dart';
import 'package:arangcada/core/widgets/sheet_drag_handle.dart';
import 'package:arangcada/core/widgets/sheet_boundary.dart';
import 'package:arangcada/core/widgets/sos_hold_button.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/ride_time_client.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/data/repositories/notifications_repository.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/app_notification.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/domain/state/driver_trip_state_machine.dart';
import 'package:arangcada/features/booking/driver_matched_screen.dart';
import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:arangcada/features/profile/profile_detail_screens.dart';
import 'package:arangcada/features/trip/active_trip_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Rides extends ChangeNotifier implements SupabaseRideRepository {
  @override
  List<Map<String, dynamic>> get trips => [];
  @override
  bool heartbeatStale = false;
  @override
  Null get publishedGps => null;
  @override
  Future<LocationFix> readDriverFix({bool automatic = false}) async =>
      throw const LocationFailure(LocationFailureReason.timeout, 'No fix');
  @override
  Map<String, dynamic>? get activeTrip => null;
  @override
  DateTime? offerSeenAt(String tripId) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Notifications implements NotificationsRepository {
  @override
  List<AppNotificationRecord> history() => const [];
  @override
  Future<void> markRead(String id) async {}
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Fredoka',
    )..addFont(rootBundle.load('assets/fonts/Fredoka-Variable.ttf'))).load();
  });
  final now = DateTime.utc(2026, 12, 29, 9);
  late DemoState state;
  late _Rides rides;
  setUp(() {
    state = DemoState(now: () => now);
    rides = _Rides();
    addTearDown(rides.dispose);
    addTearDown(state.dispose);
  });

  void prepareRide({required bool pickup}) {
    state
      ..setDestination(DemoData.places[1])
      ..setActiveBooking(
        DemoBooking.draft(
            pickupName: 'Town square',
            destinationName: 'Community centre',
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
          ..status = pickup
              ? BookingStatus.approaching
              : BookingStatus.inProgress
          ..driverAcceptedAt = now.subtract(const Duration(seconds: 14)),
      )
      ..liveTripId = 'ride'
      ..liveDriverName = 'QA Driver';
    if (!pickup) {
      state.completionAvailableAt = now.add(const Duration(seconds: 47));
    }
  }

  void prepareDriver() {
    state.setCurrentUser(
      const DemoUser(
        email: 'driver@example.test',
        displayName: 'QA Driver',
        role: DemoRole.driver,
      ),
    );
    state.driverTrip.status = DriverTripStatus.completed;
  }

  Future<void> show(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(411, 914),
    double scale = 2,
    SheetExpansionMemory? memory,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (memory != null) sheetExpansionProvider.overrideWithValue(memory),
          demoStateProvider.overrideWithValue(state),
          notificationsRepositoryProvider.overrideWithValue(_Notifications()),
          liveRideRepositoryProvider.overrideWithValue(rides),
          rideNowProvider.overrideWithValue(() => now),
          driverRecordsProvider.overrideWith((ref) async => null),
          driverScreenAwakeProvider.overrideWithValue((_) async {}),
        ],
        child: MaterialApp(
          theme: AppTheme.current,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              padding: const EdgeInsets.only(top: 28, bottom: 20),
            ),
            child: child!,
          ),
          home: page,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
  }

  for (final size in [
    const Size(320, 568),
    const Size(384, 856),
    const Size(411, 914),
  ]) {
    testWidgets(
      'text stops and system limit remain readable at 200% on $size',
      (tester) async {
        const channel = MethodChannel(
          'dexterous.com/flutter/local_notifications',
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (_) async => true,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        await show(tester, const AppSettingsScreen(), size: size);
        for (final label in ['Regular', '+', '++', '+++']) {
          final text = find.text(label);
          final paragraph = tester.renderObject<RenderParagraph>(text);
          expect(
            paragraph.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(paragraph.size.width + 0.5),
            reason: label,
          );
        }
        expect(find.textContaining('200%'), findsOneWidget);
        expect(
          tester.getSize(find.byType(Slider)).height,
          greaterThanOrEqualTo(48),
        );
      },
    );
  }

  for (final pickup in [true, false]) {
    testWidgets(
      'resting ${pickup ? "pickup" : "arrival"} fits content above pinned actions at 200%',
      (tester) async {
        prepareRide(pickup: pickup);
        await show(
          tester,
          pickup
              ? DriverMatchedScreen(now: () => now)
              : const ActiveTripScreen(),
        );
        final handle = find.byType(SheetDragHandle);
        final footer = pickup
            ? find.widgetWithText(OutlinedButton, 'Message')
            : find.byType(SosHoldButton);
        final last = pickup
            ? find.textContaining('Driver en route')
            : find.widgetWithText(ArangButton, 'Finish ride');
        expect(last.hitTestable(), findsOneWidget);
        final gap = tester.getRect(footer).top - tester.getRect(last).bottom;
        expect(gap, inInclusiveRange(8, 24));
        expect(tester.getRect(footer).bottom, lessThanOrEqualTo(914 - 20));
        final top = tester.getRect(handle).top;
        if (pickup) {
          expect(
            tester.getRect(find.byType(LiveMapView)).bottom,
            closeTo(top, 1),
          );
        }
        final panel = find.byType(ElasticSheetSurface);
        final pinned = tester.getRect(footer).bottom;
        final drag = await tester.startGesture(tester.getCenter(handle));
        await drag.moveBy(const Offset(0, -36));
        await tester.pump();
        final moved = tester.getRect(panel).top;
        await drag.moveBy(const Offset(0, -80));
        await tester.pump();
        expect(moved - tester.getRect(panel).top, closeTo(80, 1));
        expect(tester.getRect(footer).bottom, closeTo(pinned, 1));
        await drag.moveBy(const Offset(0, -380));
        await drag.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(tester.getRect(handle).top, closeTo(28, 1));
        expect(footer.hitTestable(), findsOneWidget);
        await tester.tap(handle);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(tester.getRect(handle).top, closeTo(top, 1));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  // AGY's independent inherited-expanded probe on caa1504 reproduced a
  // 62dp pickup / 108dp arrival jump between 219ms and 220ms. Keep its
  // fixture, sampling cadence and 10dp last-frame limit, plus compact hosts
  // and normal text. Compare the target with a fresh collapsed sheet.
  for (final (size, scale) in [
    (const Size(411, 914), 2.0),
    (const Size(411, 914), 1.0),
    (const Size(320, 568), 2.0),
  ]) {
    for (final pickup in [true, false]) {
      testWidgets(
        'inherited expanded ${pickup ? "pickup" : "arrival"} first collapse '
        'is continuous at $size scale $scale',
        (tester) async {
          prepareRide(pickup: pickup);
          Widget page() => pickup
              ? DriverMatchedScreen(now: () => now)
              : const ActiveTripScreen();
          await show(
            tester,
            page(),
            size: size,
            scale: scale,
            memory: SheetExpansionMemory()..expanded = true,
          );
          final panel = find.byType(ElasticSheetSurface);
          final handle = find.byType(SheetDragHandle);
          final footer = pickup
              ? find.widgetWithText(OutlinedButton, 'Message')
              : find.byType(SosHoldButton);
          final pinned = tester.getRect(footer).bottom;
          expect(tester.getSize(panel).height, closeTo(size.height, 1));
          expect(AppMotion.sheet, const Duration(milliseconds: 220));
          expect(footer.hitTestable(), findsOneWidget);
          await tester.tap(handle);

          final tops = <double>[];
          for (final delta in [0, 110, 90, 19, 1, 0, 50]) {
            await tester.pump(Duration(milliseconds: delta));
            expect(tester.takeException(), isNull);
            tops.add(tester.getRect(panel).top);
            expect(tester.getRect(footer).bottom, closeTo(pinned, 1));
            expect(footer.hitTestable(), findsOneWidget);
          }
          final lastFrameJump = (tops.last - tops[3]).abs();
          debugPrint(
            'First-collapse ${pickup ? "pickup" : "arrival"} $size '
            'scale $scale: tops=$tops lastFrameJump=$lastFrameJump',
          );
          expect(
            lastFrameJump,
            lessThanOrEqualTo(10),
            reason: 'No compact-height snap at the last frame',
          );
          for (var i = 1; i < tops.length; i++) {
            expect(tops[i], greaterThanOrEqualTo(tops[i - 1] - 1));
          }
          expect(tops.last, greaterThan(0));
          final settledHeight = tester.getSize(panel).height;
          await tester.pumpWidget(const SizedBox());
          await show(
            tester,
            page(),
            size: size,
            scale: scale,
            memory: SheetExpansionMemory(),
          );
          expect(tester.getSize(panel).height, closeTo(settledHeight, 1));
          expect(tester.getRect(footer).bottom, closeTo(pinned, 1));
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final pickup in [true, false]) {
    testWidgets('inherited expanded ${pickup ? "pickup" : "arrival"} remains '
        'continuous when a drag settles to compact content', (tester) async {
      prepareRide(pickup: pickup);
      await show(
        tester,
        pickup ? DriverMatchedScreen(now: () => now) : const ActiveTripScreen(),
        memory: SheetExpansionMemory()..expanded = true,
      );
      final panel = find.byType(ElasticSheetSurface);
      final handle = find.byType(SheetDragHandle);
      final footer = pickup
          ? find.widgetWithText(OutlinedButton, 'Message')
          : find.byType(SosHoldButton);
      final pinned = tester.getRect(footer).bottom;
      final drag = await tester.startGesture(tester.getCenter(handle));
      await drag.moveBy(const Offset(0, 40));
      await tester.pump();
      final firstTop = tester.getRect(panel).top;
      await drag.moveBy(const Offset(0, 280));
      await tester.pump();
      final releasedTop = tester.getRect(panel).top;
      expect(releasedTop - firstTop, closeTo(280, 1));
      expect(tester.getRect(footer).bottom, closeTo(pinned, 1));
      await drag.up();
      await tester.pump();
      await tester.pump(); // apply the compact measurement
      expect(tester.getRect(panel).top, closeTo(releasedTop, 1));
      expect(tester.getRect(footer).bottom, closeTo(pinned, 1));
      await tester.pump(const Duration(milliseconds: 219));
      final beforeLast = tester.getRect(panel).top;
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getRect(panel).top, closeTo(beforeLast, 10));
      expect(tester.getRect(footer).bottom, closeTo(pinned, 1));
      expect(footer.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'requests stay paused through rating until availability returns',
    (tester) async {
      prepareDriver();
      await show(tester, const DriverHomeScreen());
      final toggle = find.byType(Switch);
      void locked() {
        expect(tester.widget<Switch>(toggle).onChanged, isNull);
        expect(find.text("You're online"), findsNothing);
        expect(find.text('You can receive ride requests.'), findsNothing);
        expect(find.text('Requests paused'), findsOneWidget);
        expect(tester.widget<Switch>(toggle).value, isFalse);
      }

      locked();
      expect(find.text('Rate Passenger'), findsOneWidget);
      state.driverTripRating = 5;
      state.driverChanged();
      await tester.pump();
      locked();
      expect(find.text('Finish'), findsOneWidget);
      state.driverTrip.status = DriverTripStatus.offline;
      state.driverChanged();
      await tester.pump();
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(tester.widget<Switch>(toggle).onChanged, isNotNull);
      state.driverTrip.status = DriverTripStatus.available;
      state.driverChanged();
      await tester.pump();
      expect(tester.widget<Switch>(toggle).value, isTrue);
      expect(find.text('You can receive ride requests.'), findsOneWidget);
      rides.heartbeatStale = true;
      state.driverChanged();
      await tester.pump();
      expect(find.text('You can receive ride requests.'), findsNothing);
      expect(find.textContaining('Reconnecting'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
