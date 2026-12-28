import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/core/geo/haversine.dart';
import 'package:arangcada/core/widgets/arang_ui.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/data/repositories/notifications_repository.dart';
import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/app_notification.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/core/widgets/philippine_peso_icon.dart';
import 'package:arangcada/features/home/commuter_home_screen.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeNotificationsRepository implements NotificationsRepository {
  _FakeNotificationsRepository(this.items);

  final List<AppNotificationRecord> items;

  @override
  List<AppNotificationRecord> history() => items;

  @override
  Future<void> markRead(String id) async {}
}

class _LocationSpy implements LocationRepository {
  _LocationSpy({
    this.fail = false,
    this.coordinate = const GeoCoordinate(
      latitude: 14.2085,
      longitude: 121.1555,
    ),
  });

  bool fail;
  LocationFailureReason reason = LocationFailureReason.unavailable;
  final GeoCoordinate coordinate;
  int requests = 0;
  bool granted = false;

  @override
  Future<bool> hasPermission() async => granted;

  @override
  Future<LocationFix> currentLocation() async {
    requests++;
    if (fail) {
      throw LocationFailure(reason, 'Location is unavailable right now.');
    }
    return LocationFix(
      coordinate: coordinate,
      accuracyMeters: 18,
      timestamp: DateTime.utc(2026, 8, 25),
    );
  }
}

void main() {
  Future<DemoState> render(
    WidgetTester tester, {
    required DemoUser user,
    required _LocationSpy location,
    List<AppNotificationRecord> notifications = const [],
    DemoPlace? pickup,
  }) async {
    final state = DemoState(initialUser: user);
    if (pickup != null) state.setPickup(pickup);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          locationRepositoryProvider.overrideWithValue(location),
          notificationsRepositoryProvider.overrideWithValue(
            _FakeNotificationsRepository(notifications),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.current,
          home: const CommuterHomeScreen(),
        ),
      ),
    );
    await tester.pump();
    return state;
  }

  // A ride left running had no way back from Home, and booking again failed.
  testWidgets('a ride still running offers Resume, a finished one does not', (
    tester,
  ) async {
    final state = await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
      ),
      location: _LocationSpy(),
    );
    expect(find.text('Resume'), findsNothing);

    final booking = DemoBooking.draft(
      pickupName: 'Pickup',
      destinationName: 'Destination',
      rideType: RideType.special,
      passengerCount: 1,
      userFareClass: UserFareClass.regular,
      paymentMethod: PaymentMethod.cash,
      fareQuote: const FareCalculator().quote(
        distanceMeters: 2000,
        rideType: RideType.special,
        passengerCount: 1,
        discountClass: DiscountClass.full,
      ),
    )..status = BookingStatus.searching;
    state.setActiveBooking(booking);
    await tester.pump();
    expect(find.text('You have a ride in progress'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    // Render the bottom of the ListView, so absence can't be explained by
    // its lazy builder discarding offscreen children.
    final helper = find.text('Your driver appears here once assigned.');
    await tester.scrollUntilVisible(
      helper,
      180,
      scrollable: find
          .ancestor(of: find.text('Resume'), matching: find.byType(Scrollable))
          .first,
    );
    expect(helper.hitTestable(), findsOneWidget);
    for (final phase in [
      BookingStatus.matched,
      BookingStatus.approaching,
      BookingStatus.inProgress,
    ]) {
      booking.status = phase;
      state.bookingChanged();
      await tester.pump();
      expect(helper, findsNothing, reason: phase.name);
    }
    await tester.dragFrom(const Offset(35, 180), const Offset(0, 1600));
    await tester.pumpAndSettle();
    expect(find.text('Resume'), findsOneWidget);

    booking.status = BookingStatus.completed;
    state.bookingChanged();
    await tester.pump();
    expect(find.text('Resume'), findsNothing);
  });

  testWidgets('real commuters request GPS and start from their live pickup', (
    tester,
  ) async {
    final location = _LocationSpy();
    await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
        isInternalTester: true,
      ),
      location: location,
    );

    expect(location.requests, 1);
    expect(find.text('Current location'), findsWidgets);
  });

  testWidgets('local demo commuters never request permission unprompted', (
    tester,
  ) async {
    final location = _LocationSpy();
    await render(
      tester,
      user: const DemoUser(
        email: 'commuter@arangcada.demo',
        displayName: 'Demo Commuter',
        role: DemoRole.commuter,
      ),
      location: location,
    );

    expect(location.requests, 0);
  });

  // Found in the live beta test: Home kept the last ride's pickup street.
  testWidgets('a finished trip pickup goes back to GPS', (tester) async {
    final state = await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
        isInternalTester: true,
      ),
      location: _LocationSpy(),
      pickup: const DemoPlace(
        id: 'live-pickup-old-trip',
        name: 'Manchester Street',
        address: 'Live trip pickup',
        coordinate: GeoCoordinate(latitude: 14.25, longitude: 121.13),
      ),
    );

    expect(state.pickup.id, 'gps');
    expect(find.text('Manchester Street'), findsNothing);
  });

  testWidgets('GPS does not replace a manually chosen pickup', (tester) async {
    final state = await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
        isInternalTester: true,
      ),
      location: _LocationSpy(),
      pickup: DemoData.places.last,
    );

    expect(state.pickup, same(DemoData.places.last));
  });

  testWidgets(
    'when GPS is outside Calamba City, pickup shows Out of Service Area',
    (tester) async {
      final location = _LocationSpy(
        coordinate: const GeoCoordinate(latitude: 14.2825, longitude: 121.115),
      );
      await render(
        tester,
        user: const DemoUser(
          email: 'commuter@example.com',
          displayName: 'Connected Commuter',
          role: DemoRole.commuter,
        ),
        location: location,
      );

      expect(location.requests, 1);
      expect(find.text('Out of Service Area'), findsOneWidget);
      expect(
        find.text('Rides can only be booked inside Calamba City.'),
        findsOneWidget,
      );
    },
  );

  // Found on a real phone: booking from the Cabuyao test zone worked for a
  // tester while Home still called the pickup out of service.
  testWidgets('internal testers in the Cabuyao test zone see a real pickup', (
    tester,
  ) async {
    await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
        isInternalTester: true,
      ),
      location: _LocationSpy(
        coordinate: const GeoCoordinate(latitude: 14.2825, longitude: 121.115),
      ),
    );

    expect(find.text('Out of Service Area'), findsNothing);
    expect(find.text('Current location'), findsOneWidget);
    expect(
      find.text('Rides can only be booked inside Calamba City.'),
      findsNothing,
    );
  });

  group('notification bell dot', () {
    testWidgets('hidden when there is no unread history', (tester) async {
      await render(
        tester,
        user: const DemoUser(
          email: 'commuter@example.com',
          displayName: 'Connected Commuter',
          role: DemoRole.commuter,
          isInternalTester: true,
        ),
        location: _LocationSpy(),
        notifications: [
          AppNotificationRecord(
            id: '1',
            title: 'Receipt ready',
            body: 'Your completed ride receipt is available in Trips.',
            receivedAt: DateTime.now(),
            data: const {},
            read: true,
          ),
        ],
      );

      final bell = tester.widget<ArangIconButton>(
        find.widgetWithIcon(ArangIconButton, Icons.notifications_outlined),
      );
      expect(bell.showDot, isFalse);
    });

    testWidgets('shown when at least one entry is unread', (tester) async {
      await render(
        tester,
        user: const DemoUser(
          email: 'commuter@example.com',
          displayName: 'Connected Commuter',
          role: DemoRole.commuter,
          isInternalTester: true,
        ),
        location: _LocationSpy(),
        notifications: [
          AppNotificationRecord(
            id: '1',
            title: 'Driver assigned',
            body: 'Marco Dela Cruz is heading to your pickup point.',
            receivedAt: DateTime.now(),
            data: const {},
            read: false,
          ),
        ],
      );

      final bell = tester.widget<ArangIconButton>(
        find.widgetWithIcon(ArangIconButton, Icons.notifications_outlined),
      );
      expect(bell.showDot, isTrue);
    });
  });

  testWidgets('know your fare row renders PhilippinePesoIcon', (tester) async {
    final location = _LocationSpy();
    await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
        isInternalTester: true,
      ),
      location: location,
    );

    expect(find.text('Know your fare'), findsOneWidget);
    expect(find.byType(PhilippinePesoIcon), findsOneWidget);
  });

  testWidgets('GPS failure never displays Crossing as the pickup or map', (
    tester,
  ) async {
    final state = await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
      ),
      location: _LocationSpy(fail: true),
    );

    expect(state.hasPickup, isFalse);
    expect(find.text('Calamba Crossing Terminal'), findsNothing);
    expect(find.text('Location unavailable'), findsWidgets);
    expect(find.text('GPS unavailable'), findsOneWidget);
  });

  testWidgets('GPS in Cabuyao is shown instead of a Calamba fallback', (
    tester,
  ) async {
    final state = await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
      ),
      location: _LocationSpy(
        coordinate: const GeoCoordinate(latitude: 14.31, longitude: 121.13),
      ),
    );

    expect(state.pickup.id, 'gps');
    expect(state.pickup.coordinate.latitude, 14.31);
    expect(find.text('Calamba Crossing Terminal'), findsNothing);
  });

  testWidgets('a denied GPS request is not repeated by silent home refresh', (
    tester,
  ) async {
    final location = _LocationSpy(fail: true);
    await render(
      tester,
      user: const DemoUser(
        email: 'user@example.test',
        displayName: 'Test',
        role: DemoRole.commuter,
      ),
      location: location,
    );
    await tester.pump(const Duration(seconds: 30));
    expect(location.requests, 1);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(location.requests, 2);
  });

  testWidgets('GPS refreshes while the home screen remains open', (
    tester,
  ) async {
    final location = _LocationSpy()..granted = true;
    await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
      ),
      location: location,
    );

    await tester.pump(const Duration(seconds: 15));
    expect(location.requests, 2);
  });

  // Found in a render of failure states: one GPS timeout on a background
  // refresh flipped the pickup to "Location unavailable" until the next one.
  testWidgets('one missed background reading keeps the last GPS pickup', (
    tester,
  ) async {
    final location = _LocationSpy()..granted = true;
    final state = await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
      ),
      location: location,
    );
    expect(find.text('Live GPS'), findsOneWidget);
    location
      ..fail = true
      ..reason = LocationFailureReason.timeout;
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(location.requests, 2);
    expect(state.pickup.id, 'gps');
    expect(find.text('Live GPS'), findsOneWidget);
    expect(find.text('Location unavailable'), findsNothing);
  });

  // The same render showed "Location unavailable" in the pickup row with no
  // reason and no Try again once an earlier GPS pickup was held.
  testWidgets('location switched off later explains itself and offers retry', (
    tester,
  ) async {
    final location = _LocationSpy()..granted = true;
    await render(
      tester,
      user: const DemoUser(
        email: 'commuter@example.com',
        displayName: 'Connected Commuter',
        role: DemoRole.commuter,
      ),
      location: location,
    );
    location
      ..fail = true
      ..reason = LocationFailureReason.serviceDisabled;
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.text('GPS unavailable'), findsOneWidget);
    expect(find.text('Location is unavailable right now.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('No GPS position yet'), findsOneWidget);
  });
}
