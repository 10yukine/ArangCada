import 'dart:async';
import 'dart:convert';

import 'package:arangcada/core/geo/haversine.dart';
import 'package:arangcada/core/widgets/map/live_map_view.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/notifications_repository.dart';
import 'package:arangcada/domain/models/app_notification.dart';
import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:arangcada/data/remote/android_trip_tracking.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/mock/mock_fare_repository.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/domain/state/driver_trip_state_machine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Gps implements LocationRepository {
  bool allowed = true;
  @override
  Future<bool> hasPermission() async => allowed;

  int calls = 0;
  var fix = LocationFix(
    coordinate: const GeoCoordinate(latitude: 14.2160, longitude: 121.1660),
    accuracyMeters: 12,
    timestamp: DateTime.utc(2026, 9),
  );
  LocationFailure? failure;
  Completer<LocationFix>? pending;

  @override
  Future<LocationFix> currentLocation() async {
    calls++;
    if (failure case final failure?) throw failure;
    return pending?.future ?? Future.value(fix);
  }
}

class _NoNotifications implements NotificationsRepository {
  @override
  List<AppNotificationRecord> history() => const [];

  @override
  Future<void> markRead(String id) async {}
}

// complete_trip sets the driver offline on the server. The app used to keep
// showing Online and never told the server otherwise, so a driver who finished
// a trip silently stopped receiving offers.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  late SupabaseClient client;
  late DemoState state;
  late _Gps gps;
  late SupabaseRideRepository rides;
  late List<Map<String, dynamic>> heartbeats;
  Completer<void>? holdHeartbeat;
  late List<Map<String, dynamic>> tripLocations;
  // SQLSTATE the server answers set_driver_availability with, from the n-th
  // call on; null accepts every call.
  String? refuseWith;
  String? locationError;
  var refuseFrom = 0;

  setUp(() async {
    heartbeats = [];
    holdHeartbeat = null;
    tripLocations = [];
    refuseWith = null;
    locationError = null;
    refuseFrom = 0;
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
              'id': 'driver',
              'email': 'driver@example.test',
              'aud': 'authenticated',
              'role': 'authenticated',
              'app_metadata': {},
              'user_metadata': {},
              'created_at': '2026-09-01T00:00:00Z',
            },
          };
        } else if (path.endsWith('/rpc/set_driver_availability')) {
          heartbeats.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (heartbeats.last['p_online'] == true) {
            await holdHeartbeat?.future;
          }
          if (refuseWith != null && heartbeats.length >= refuseFrom) {
            status = 403;
            data = {'code': refuseWith, 'message': 'refused'};
          } else {
            data = {
              'is_online': true,
              'latitude': 14.2160,
              'longitude': 121.1660,
            };
          }
        } else if (path.endsWith('/rpc/accept_ride')) {
          data = {'id': 'ride', 'driver_id': 'driver', 'status': 'accepted'};
        } else if (path.endsWith('/rpc/publish_driver_location')) {
          tripLocations.add(jsonDecode(request.body) as Map<String, dynamic>);
          await holdHeartbeat?.future;
          if (locationError != null) {
            status = switch (locationError) {
              'PGRST301' || 'PGRST302' || 'PGRST303' => 401,
              '42501' => 403,
              '22023' => 400,
              _ => 500,
            };
            data = {'code': locationError, 'message': 'unavailable'};
          }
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
      email: 'driver@example.test',
      password: 'test',
    );
    state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@example.test',
        displayName: 'Test Driver',
        role: DemoRole.driver,
      ),
    );
    rides = SupabaseRideRepository(
      client,
      state,
      gps = _Gps(),
      const MockFareRepository(),
    );
    // Let the constructor's initial stream fetches finish.
    await settle();
  });

  tearDown(() async {
    rides.dispose();
    state.dispose();
    await client.dispose();
  });

  const channel = MethodChannel('ph.calamba.arangcada/trip_location');
  final commands = <MethodCall>[];
  Future<AndroidTripTracking> withService({
    bool allowed = true,
    bool Function()? checkLease,
  }) async {
    rides.dispose();
    commands.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      commands.add(call);
      if (call.method == 'check') return checkLease?.call() ?? true;
      return call.method != 'start' || allowed;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final tracking = AndroidTripTracking()
      ..didChangeAppLifecycleState(AppLifecycleState.resumed);
    rides = SupabaseRideRepository(
      client,
      state,
      gps,
      const MockFareRepository(),
      tracking: tracking,
    );
    await settle();
    return tracking;
  }

  void receive(
    String status, {
    String driver = 'driver',
    String trip = 'ride',
  }) {
    rides.receiveTripsForTest([
      {'id': trip, 'driver_id': driver, 'status': status},
    ]);
  }

  test(
    'locked and swiped trip uses one publisher through pickup and arrival',
    () async {
      final tracking = await withService();
      receive('driver_assigned');
      await settle();
      expect(commands, isEmpty);
      receive('accepted');
      await settle();
      expect(commands.first.method, 'start');
      tracking.didChangeAppLifecycleState(AppLifecycleState.paused);
      receive('arrived');
      await rides.publishLocationNow();
      receive('in_progress');
      tracking.didChangeAppLifecycleState(AppLifecycleState.detached);
      final writes = tripLocations.length;
      await rides.publishLocationNow();
      expect(tripLocations.length, writes + 1);
      expect(commands.last.method, 'renew');
      expect(commands.where((c) => c.method == 'start'), hasLength(1));
      expect(commands.every((c) => c.arguments is int), isTrue);
      receive('completed');
      await settle();
      expect(commands.last.method, 'stop');
      expect(commands.last.arguments, commands.first.arguments);
      final after = gps.calls;
      await rides.publishLocationNow();
      expect(gps.calls, after);
    },
  );

  test(
    'restored active trip waits until visible and cancelled ride stops',
    () async {
      final tracking = await withService();
      tracking.didChangeAppLifecycleState(AppLifecycleState.paused);
      receive('in_progress');
      await settle();
      expect(commands, isEmpty);
      expect(tripLocations, isEmpty);
      final proof = holdHeartbeat = Completer<void>();
      tracking.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle();
      expect(
        commands,
        isEmpty,
        reason: 'the sleeping snapshot is not a fresh grant',
      );
      proof.complete();
      await settle();
      await rides.publishLocationNow();
      expect(commands.map((c) => c.method), ['start', 'renew']);
      tracking.didChangeAppLifecycleState(AppLifecycleState.detached);
      receive('cancelled_by_rider');
      await settle();
      expect(commands.last.method, 'stop');
      expect(heartbeats, isEmpty);
    },
  );

  test(
    'service refusal preserves foreground GPS and suppresses hidden fixes',
    () async {
      final tracking = await withService(allowed: false);
      receive('in_progress');
      await settle();
      expect(state.driverGpsForegroundOnly, isTrue);
      expect(tripLocations, isNotEmpty);
      tracking.didChangeAppLifecycleState(AppLifecycleState.paused);
      final before = gps.calls;
      await rides.publishLocationNow();
      expect(gps.calls, before);
      tracking.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle();
      expect(gps.calls, greaterThan(before));
      expect(commands.where((c) => c.method == 'start'), hasLength(2));
    },
  );

  test(
    'trip rejection stops background GPS but a temporary server error does not',
    () async {
      final tracking = await withService();
      receive('in_progress');
      await settle();
      tracking.didChangeAppLifecycleState(AppLifecycleState.detached);
      final renewals = commands.where((c) => c.method == 'renew').length;
      locationError = '57014';
      await rides.publishLocationNow();
      expect(commands.where((c) => c.method == 'renew'), hasLength(renewals));
      expect(commands.any((c) => c.method == 'stop'), isFalse);
      locationError = '22023';
      await rides.publishLocationNow();
      expect(commands.last.method, 'stop');
      final reads = gps.calls;
      await rides.publishLocationNow();
      expect(gps.calls, reads);
    },
  );

  test(
    'late upload after account change cannot renew the GPS service',
    () async {
      await withService();
      receive('in_progress');
      await settle();
      final pending = holdHeartbeat = Completer<void>();
      final upload = rides.publishLocationNow();
      await settle();
      state.reset();
      pending.complete();
      await upload;
      expect(commands.map((c) => c.method), ['start', 'renew', 'stop']);
    },
  );

  test(
    'a GPS read from the previous passenger cannot publish on the next ride',
    () async {
      await withService();
      receive('in_progress', trip: 'old');
      await settle();
      final oldFix = gps.fix;
      final held = gps.pending = Completer<LocationFix>();
      final prior = rides.publishLocationNow();
      await settle();
      gps.pending = null;
      gps.fix = LocationFix(
        coordinate: const GeoCoordinate(latitude: 14.41, longitude: 121.02),
        accuracyMeters: 9,
        timestamp: DateTime.now(),
      );
      receive('in_progress', trip: 'next');
      await settle();
      held.complete(oldFix);
      await prior;
      await rides.publishLocationNow();
      final next = tripLocations.where((write) => write['p_trip_id'] == 'next');
      expect(next, isNotEmpty);
      expect(
        next.every((write) => write['p_lat'] == gps.fix.coordinate.latitude),
        isTrue,
      );
    },
  );

  for (final refusal in [
    '42501',
    '22023',
    'P0002',
    'PGRST301',
    'PGRST302',
    'PGRST303',
  ]) {
    test(
      'definitive server refusal $refusal ends the background lease immediately',
      () async {
        final tracking = await withService();
        receive('in_progress');
        await settle();
        tracking.didChangeAppLifecycleState(AppLifecycleState.paused);
        locationError = refusal;
        await rides.publishLocationNow();
        expect(commands.last.method, 'stop');
        expect(tracking.canSample, isFalse);
      },
    );
  }

  for (final allowedChecks in [0, 1]) {
    test(
      'expired native lease blocks hidden work after $allowedChecks checks',
      () async {
        var checks = 0;
        final tracking = await withService(
          checkLease: () => checks++ < allowedChecks,
        );
        receive('in_progress');
        await settle();
        tracking.didChangeAppLifecycleState(AppLifecycleState.paused);
        final reads = gps.calls;
        final writes = tripLocations.length;
        await rides.publishLocationNow();
        expect(checks, allowedChecks + 1);
        expect(gps.calls, reads + allowedChecks);
        expect(tripLocations, hasLength(writes));
        expect(tracking.canSample, isFalse);
        expect(commands.last.method, 'stop');
      },
    );
  }

  test('a different driver cannot own a background location service', () async {
    await withService();
    receive('in_progress', driver: 'other');
    await settle();
    expect(commands, isEmpty);
    expect(tripLocations, isEmpty);
    expect(gps.calls, 0);
  });

  Future<void> showDashboard(
    WidgetTester tester, {
    double width = 440,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = Size(width, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          locationRepositoryProvider.overrideWithValue(gps),
          liveRideRepositoryProvider.overrideWithValue(rides),
          notificationsRepositoryProvider.overrideWithValue(_NoNotifications()),
          driverScreenAwakeProvider.overrideWithValue((_) async {}),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const DriverHomeScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'the driver sees consent before Accept and a fallback if Android refuses',
    (tester) async {
      final tracking = await tester.runAsync(() => withService(allowed: false));
      receive('driver_assigned');
      await showDashboard(tester);
      final consent = find.textContaining('With the trip GPS notification on');
      expect(consent, findsOneWidget);
      expect(commands.where((call) => call.method == 'start'), isEmpty);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Accept'));
      await tester.tap(find.widgetWithText(FilledButton, 'Accept'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(commands.where((call) => call.method == 'start'), hasLength(1));
      expect(state.driverTrip.status, DriverTripStatus.accepted);
      expect(
        find.text('Keep ArangCada open. Background GPS is unavailable.'),
        findsOneWidget,
      );
      tracking!.didChangeAppLifecycleState(AppLifecycleState.paused);
      final prior = tripLocations.length;
      await rides.publishLocationNow();
      expect(tripLocations.length, prior);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  // A render at 320 dp and 1.3x text left the GPS message a few letters wide
  // beside its Try again button, breaking words mid-way.
  testWidgets('the GPS message keeps the row width on a small phone', (
    tester,
  ) async {
    gps.allowed = false;
    await showDashboard(tester, width: 320, textScale: 1.3);
    await tester.pump();
    final message = find.textContaining('Allow location access');
    expect(message, findsOneWidget);
    expect(tester.getSize(message).width, greaterThan(200));
    final retry = find.widgetWithText(TextButton, 'Try again');
    expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
    expect(
      tester.getRect(message).top -
          tester.getRect(find.text('GPS unavailable')).bottom,
      lessThan(52),
      reason: 'Do not reserve an empty map before the reason',
    );
    expect(
      tester.getRect(retry).top - tester.getRect(message).bottom,
      lessThan(16),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a pending fix is not labelled as a GPS failure', (tester) async {
    final pending = gps.pending = Completer<LocationFix>();
    try {
      await showDashboard(tester);
      await tester.pump();
      expect(find.text('No fix yet'), findsOneWidget);
      expect(find.text('GPS unavailable'), findsNothing);
      expect(find.text('Waiting for device GPS…'), findsOneWidget);
      expect(gps.calls, greaterThan(0));
      pending.complete(gps.fix);
      await tester.pump();
      await tester.pump();
      expect(find.text('Live GPS'), findsOneWidget);
    } finally {
      if (!pending.isCompleted) pending.complete(gps.fix);
      gps.pending = null;
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'the location heading and status stack instead of clipping at 200%',
    (tester) async {
      gps.allowed = false;
      await showDashboard(tester, width: 320, textScale: 2);
      await tester.pump();
      final title = find.text('Your location');
      final status = find.text('GPS unavailable');
      await tester.scrollUntilVisible(
        title,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<Text>(title).maxLines, isNull);
      expect(
        tester.getRect(title).bottom,
        lessThanOrEqualTo(tester.getRect(status).top),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'denied GPS never prompts on dashboard timers, retry still works',
    (tester) async {
      gps.allowed = false;
      await showDashboard(tester);
      await tester.pump(const Duration(seconds: 30));
      expect(gps.calls, 0);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('No GPS position yet'), findsNothing);
      expect(find.textContaining('Allow location access'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(gps.calls, 1);
      gps.allowed = true;
      await rides.setDriverOnline(true);
      await tester.pump();
      gps.allowed = false;
      final reads = gps.calls;
      final writes = heartbeats.length;
      await tester.pump(const Duration(seconds: 15));
      expect(gps.calls, reads);
      expect(heartbeats.length, writes);
      expect(
        rides.publishedGps?.error?.reason,
        LocationFailureReason.permissionDenied,
      );
      gps.allowed = true;
      await tester.pump(const Duration(seconds: 15));
      expect(heartbeats.length, writes + 1);
      await rides.setDriverOnline(false);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('dashboard and publisher use one fix per idle interval', (
    tester,
  ) async {
    await rides.setDriverOnline(true);
    await tester.pump();
    final beforeMount = gps.calls;
    expect(rides.publishedGps?.fix, same(gps.fix));
    await showDashboard(tester);
    expect(gps.calls, beforeMount, reason: 'mount reuses the published fix');
    expect(find.text('Live GPS'), findsOneWidget);
    for (var tick = 1; tick <= 3; tick++) {
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      expect(gps.calls, beforeMount + tick);
      final map = tester.widget<LiveMapView>(find.byType(LiveMapView));
      expect(map.center, gps.fix.coordinate);
    }

    final beforeOffline = gps.calls;
    await rides.setDriverOnline(false);
    await tester.pump();
    expect(
      gps.calls,
      beforeOffline + 1,
      reason: 'offline map gets its own fix',
    );
    final writes = heartbeats.length;
    await tester.pump(const Duration(seconds: 15));
    expect(gps.calls, beforeOffline + 2);
    expect(heartbeats.length, writes);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 30));
    expect(gps.calls, beforeOffline + 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(gps.calls, beforeOffline + 3);
    await tester.pumpWidget(const SizedBox());
  });

  test('GPS failure clears proximity until a precise fix returns', () async {
    state.driverTrip.status = DriverTripStatus.inProgress;
    state.liveTripId = 'trip-1';
    await rides.publishLocationNow();
    expect(state.liveDriverLocation, gps.fix.coordinate);

    gps.allowed = false;
    await rides.publishLocationNow();
    expect(state.liveDriverLocation, isNull);
    expect(tripLocations, hasLength(1));

    gps.allowed = true;
    await rides.publishLocationNow();
    expect(state.liveDriverLocation, gps.fix.coordinate);
    expect(tripLocations, hasLength(2));
  });

  test('trip restored during go-online stays active after the reply', () async {
    final hold = holdHeartbeat = Completer<void>();
    final pending = rides.setDriverOnline(true);
    await settle();
    expect(heartbeats, hasLength(1));
    rides.receiveTripsForTest([
      {'id': 'restored', 'driver_id': 'driver', 'status': 'in_progress'},
    ]);
    hold.complete();
    await pending;
    expect(state.driverTrip.status, DriverTripStatus.inProgress);
    expect(state.liveTripId, 'restored');
    await rides.publishLocationNow();
    expect(tripLocations.last['p_trip_id'], 'restored');
  });

  test('late idle refusal cannot take a restored trip offline', () async {
    state.driverTrip.status = DriverTripStatus.available;
    final hold = holdHeartbeat = Completer<void>();
    refuseWith = '42501';
    final pending = rides.publishLocationNow();
    await settle();
    expect(heartbeats, hasLength(1));
    rides.receiveTripsForTest([
      {'id': 'restored', 'driver_id': 'driver', 'status': 'in_progress'},
    ]);
    hold.complete();
    await pending;
    expect(state.driverTrip.status, DriverTripStatus.inProgress);
    expect(state.liveTripId, 'restored');
    await rides.publishLocationNow();
    expect(tripLocations.single['p_trip_id'], 'restored');
  });

  testWidgets('online dashboard shows coarse fix, denial and recovery', (
    tester,
  ) async {
    await rides.setDriverOnline(true);
    await tester.pump();
    await showDashboard(tester);
    final writes = heartbeats.length;
    gps.fix = LocationFix(
      coordinate: gps.fix.coordinate,
      accuracyMeters: 200,
      timestamp: gps.fix.timestamp,
    );
    await rides.publishLocationNow();
    await tester.pump();
    expect(find.textContaining('GPS is approximate'), findsOneWidget);
    expect(state.liveDriverLocation, isNull);
    expect(find.text('Live GPS'), findsNothing);
    expect(rides.publishedGps?.fix, same(gps.fix));
    expect(heartbeats.length, writes);
    const denied = LocationFailure(
      LocationFailureReason.permissionDenied,
      'Allow location',
    );
    gps.failure = denied;
    await rides.publishLocationNow();
    await tester.pump();
    expect(find.text(denied.message), findsOneWidget);
    expect(rides.publishedGps?.error, same(denied));
    expect(rides.publishedGps?.fix, isNull);
    expect(heartbeats.length, writes);

    gps.failure = null;
    gps.fix = LocationFix(
      coordinate: const GeoCoordinate(latitude: 14.22, longitude: 121.17),
      accuracyMeters: 8,
      timestamp: DateTime.utc(2026, 9, 2),
    );
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.text('Live GPS'), findsOneWidget);
    expect(heartbeats.length, writes + 1, reason: 'retry uses the publisher');
    expect(
      tester.widget<LiveMapView>(find.byType(LiveMapView)).center,
      gps.fix.coordinate,
    );
    await rides.setDriverOnline(false);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a blocked heartbeat does not freeze the online dashboard GPS', (
    tester,
  ) async {
    await rides.setDriverOnline(true);
    await tester.pump();
    await showDashboard(tester);
    final hold = holdHeartbeat = Completer<void>();
    try {
      final started = heartbeats.length;
      final reads = gps.calls;
      await tester.pump(const Duration(seconds: 15));
      expect(heartbeats.length, started + 1);
      expect(gps.calls, reads + 1);
      gps.fix = LocationFix(
        coordinate: const GeoCoordinate(latitude: 14.24, longitude: 121.17),
        accuracyMeters: 11,
        timestamp: DateTime.utc(2026, 9, 3),
      );
      await tester.pump(const Duration(seconds: 15));
      expect(
        tester.widget<LiveMapView>(find.byType(LiveMapView)).center,
        gps.fix.coordinate,
      );
      expect(rides.publishedGps?.fix, same(gps.fix));
      expect(gps.calls, reads + 2);
      expect(heartbeats.length, started + 1);
      gps.fix = LocationFix(
        coordinate: gps.fix.coordinate,
        accuracyMeters: 201,
        timestamp: gps.fix.timestamp,
      );
      await tester.pump(const Duration(seconds: 15));
      expect(find.textContaining('GPS is approximate'), findsOneWidget);
      expect(gps.calls, reads + 3);
      const denied = LocationFailure(
        LocationFailureReason.permissionDenied,
        'Allow location',
      );
      gps.failure = denied;
      await tester.pump(const Duration(seconds: 15));
      expect(find.text(denied.message), findsOneWidget);
      expect(gps.calls, reads + 4);
      expect(heartbeats.length, started + 1);
      gps.failure = null;
      gps.fix = LocationFix(
        coordinate: gps.fix.coordinate,
        accuracyMeters: 8,
        timestamp: gps.fix.timestamp,
      );
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.text('Live GPS'), findsOneWidget);
      expect(gps.calls, reads + 5);
      expect(heartbeats.length, started + 1);
      holdHeartbeat = null;
      hold.complete();
      await tester.pump();
      expect(heartbeats.length, started + 1, reason: 'no queued backlog');
      await tester.pump(const Duration(seconds: 15));
      expect(heartbeats.length, started + 2);
      expect(gps.calls, reads + 6);
    } finally {
      holdHeartbeat = null;
      if (!hold.isCompleted) hold.complete();
      await tester.pump();
      await rides.setDriverOnline(false);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'stopping a blocked publisher does not restore its old sample or timer',
    (tester) async {
      await rides.setDriverOnline(true);
      await tester.pump();
      await showDashboard(tester);
      final hold = holdHeartbeat = Completer<void>();
      try {
        await tester.pump(const Duration(seconds: 15));
        final beforeOffline = gps.calls;
        await rides.setDriverOnline(false);
        await tester.pump();
        final writes = heartbeats.length;
        expect(gps.calls, beforeOffline + 1);
        expect(rides.publishedGps, isNull);
        holdHeartbeat = null;
        hold.complete();
        await tester.pump();
        await tester.pump(const Duration(seconds: 15));
        expect(heartbeats.length, writes);
        expect(gps.calls, beforeOffline + 2);
        expect(rides.publishedGps, isNull);
      } finally {
        holdHeartbeat = null;
        if (!hold.isCompleted) hold.complete();
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets('a pending GPS read is not duplicated by ticks or retry', (
    tester,
  ) async {
    await rides.setDriverOnline(true);
    await tester.pump();
    await showDashboard(tester);
    final pending = gps.pending = Completer<LocationFix>();
    final reads = gps.calls;
    final writes = heartbeats.length;
    try {
      await tester.pump(const Duration(seconds: 15));
      expect(gps.calls, reads + 1);
      await tester.pump(const Duration(seconds: 30));
      expect(gps.calls, reads + 1);
      final retry = rides.publishLocationNow();
      expect(gps.calls, reads + 1);
      pending.complete(gps.fix);
      gps.pending = null;
      await retry;
      await tester.pump();
      expect(heartbeats.length, writes + 1);
      expect(gps.calls, reads + 1);
    } finally {
      if (!pending.isCompleted) pending.complete(gps.fix);
      gps.pending = null;
      await tester.pump();
      await rides.setDriverOnline(false);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'a new online session samples without queuing a second routine write',
    (tester) async {
      await rides.setDriverOnline(true);
      await tester.pump();
      await showDashboard(tester);
      final hold = holdHeartbeat = Completer<void>();
      try {
        await tester.pump(const Duration(seconds: 15));
        await rides.setDriverOnline(false);
        await tester.pump();
        // Release the hold for the direct go-online call, but not the old
        // already-started heartbeat.
        holdHeartbeat = null;
        await rides.setDriverOnline(true);
        await tester.pump();
        final writes = heartbeats.length;
        final reads = gps.calls;
        gps.fix = LocationFix(
          coordinate: const GeoCoordinate(latitude: 14.24, longitude: 121.17),
          accuracyMeters: 13,
          timestamp: DateTime.utc(2026, 9, 4),
        );
        await tester.pump(const Duration(seconds: 15));
        expect(rides.publishedGps?.fix, same(gps.fix));
        expect(gps.calls, reads + 1);
        expect(heartbeats.length, writes);
        hold.complete();
        await tester.pump();
        expect(heartbeats.length, writes);
        expect(
          rides.publishedGps?.fix,
          same(gps.fix),
          reason: 'old completion may not change the new sample',
        );
        await tester.pump(const Duration(seconds: 15));
        expect(heartbeats.length, writes + 1);
        expect(gps.calls, reads + 2);
      } finally {
        holdHeartbeat = null;
        if (!hold.isCompleted) hold.complete();
        await tester.pump();
        await rides.setDriverOnline(false);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets(
    'held trip location writes leave pickup and active GPS intervals running',
    (tester) async {
      for (final (status, seconds) in [
        (DriverTripStatus.accepted, 5),
        (DriverTripStatus.inProgress, 4),
      ]) {
        final hold = holdHeartbeat = Completer<void>();
        final reads = gps.calls;
        final writes = tripLocations.length;
        try {
          state.driverTrip.status = status;
          state.liveTripId = 'test-trip';
          state.driverChanged();
          await tester.pump();
          expect(gps.calls, reads + 1);
          expect(tripLocations.length, writes + 1);
          await tester.pump(Duration(seconds: seconds - 1));
          expect(gps.calls, reads + 1);
          await tester.pump(const Duration(seconds: 1));
          expect(gps.calls, reads + 2);
          await tester.pump(Duration(seconds: seconds));
          expect(gps.calls, reads + 3);
          expect(tripLocations.length, writes + 1);
        } finally {
          state.driverTrip.status = DriverTripStatus.completed;
          state.driverChanged();
          holdHeartbeat = null;
          if (!hold.isCompleted) hold.complete();
          await tester.pump();
        }
      }
    },
  );

  testWidgets('going online joins a pending offline fix and preserves it', (
    tester,
  ) async {
    final pending = gps.pending = Completer<LocationFix>();
    await showDashboard(tester);
    expect(gps.calls, 1);
    final online = rides.setDriverOnline(true);
    expect(gps.calls, 1);
    final fresh = LocationFix(
      coordinate: gps.fix.coordinate,
      accuracyMeters: 17,
      timestamp: DateTime.now(),
    );
    pending.complete(fresh);
    await online;
    await tester.pump();
    expect(gps.calls, 1);
    expect(rides.publishedGps?.fix, same(fresh));
    expect(
      heartbeats.length,
      2,
      reason: 'availability write plus initial heartbeat',
    );
    expect(find.text('Live GPS'), findsOneWidget);
    await rides.setDriverOnline(false);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'going back online cannot reuse the previous session GPS read',
    () async {
      await rides.setDriverOnline(true);
      await settle();
      final old = gps.pending = Completer<LocationFix>();
      final tick = rides.publishLocationNow();
      await settle();
      await rides.setDriverOnline(false);
      heartbeats.clear();
      gps.pending = null;
      final before = gps.calls;
      final previous = gps.fix;
      gps.fix = LocationFix(
        coordinate: const GeoCoordinate(latitude: 14.23, longitude: 121.18),
        accuracyMeters: 5,
        timestamp: DateTime.now(),
      );
      final online = rides.setDriverOnline(true);
      old.complete(previous);
      await Future.wait([tick, online]);
      await settle(); // The dashboard consumes the entry fix asynchronously.
      expect(gps.calls, before + 1);
      expect(heartbeats.first['p_lat'], 14.23);
      expect(state.liveDriverLocation, gps.fix.coordinate);
    },
  );

  testWidgets('resuming an active trip checks GPS again without prompting', (
    tester,
  ) async {
    state.driverTrip.status = DriverTripStatus.accepted;
    state.liveTripId = 'trip-1';
    state.driverChanged();
    await tester.pump();
    await showDashboard(tester);
    expect(state.liveDriverLocation, gps.fix.coordinate);
    final reads = gps.calls;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    gps.allowed = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(gps.calls, reads);
    expect(state.liveDriverLocation, isNull);
    expect(
      rides.publishedGps?.error?.reason,
      LocationFailureReason.permissionDenied,
    );
    gps.allowed = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(gps.calls, reads + 1);
    expect(state.liveDriverLocation, gps.fix.coordinate);
    expect(tripLocations, hasLength(2));
    state.driverTrip.status = DriverTripStatus.completed;
    state.driverChanged();
    await tester.pumpWidget(const SizedBox());
  });

  test('a late GPS result does not revive an offline session', () async {
    await rides.setDriverOnline(true);
    await settle();
    final pending = gps.pending = Completer<LocationFix>();
    final tick = rides.publishLocationNow();
    final retry = rides.publishLocationNow();
    expect(identical(tick, retry), isTrue);
    await rides.setDriverOnline(false);
    final writes = heartbeats.length;
    pending.complete(gps.fix);
    await tick;
    expect(heartbeats.length, writes);
    expect(rides.publishedGps, isNull);
    expect(state.driverTrip.status, DriverTripStatus.offline);
  });

  test(
    'changing drivers clears the shared sample during a pending read',
    () async {
      await rides.setDriverOnline(true);
      await settle();
      final writes = heartbeats.length;
      final pending = gps.pending = Completer<LocationFix>();
      final tick = rides.publishLocationNow();
      state.setCurrentUser(
        const DemoUser(
          email: 'next-driver@example.test',
          displayName: 'Next driver',
          role: DemoRole.driver,
        ),
      );
      pending.complete(gps.fix);
      await tick;
      expect(rides.publishedGps, isNull);
      expect(heartbeats.length, writes);
    },
  );

  testWidgets(
    'restored pickup and active trips keep their 5s and 4s GPS intervals',
    (tester) async {
      for (final (status, seconds) in [
        (DriverTripStatus.accepted, 5),
        (DriverTripStatus.inProgress, 4),
      ]) {
        state.driverTrip.status = status;
        state.liveTripId = 'test-trip';
        final before = gps.calls;
        state.driverChanged();
        await tester.pump();
        expect(gps.calls, before + 1);
        await tester.pump(Duration(seconds: seconds - 1));
        expect(gps.calls, before + 1);
        await tester.pump(const Duration(seconds: 1));
        expect(gps.calls, before + 2);
        state.driverTrip.status = DriverTripStatus.completed;
        state.driverChanged();
        await tester.pump(const Duration(seconds: 15));
        expect(gps.calls, before + 2);
        expect(rides.publishedGps, isNull);
      }
    },
  );

  test(
    'closing a completed trip puts the driver back online on the server',
    () async {
      state.driverTrip.status = DriverTripStatus.completed;
      state.liveTripId = 'trip-1';

      await rides.finishDriverTrip();

      expect(heartbeats, isNotEmpty);
      expect(heartbeats.first['p_online'], true);
      expect(state.driverTrip.status, DriverTripStatus.available);
      expect(state.liveTripId, isNull);
    },
  );

  test('a cancelled pickup is closed the same way', () async {
    state.driverTrip.status = DriverTripStatus.declined;
    state.liveTripId = 'trip-1';

    await rides.finishDriverTrip();

    expect(heartbeats.first['p_online'], true);
    expect(state.driverTrip.status, DriverTripStatus.available);
    expect(state.liveTripId, isNull);
  });

  test('Online is not shown when the server refuses', () async {
    refuseWith = '42501';
    refuseFrom = 1;
    state.driverTrip.status = DriverTripStatus.completed;
    state.liveTripId = 'trip-1';

    await expectLater(
      rides.finishDriverTrip(),
      throwsA(isA<PostgrestException>()),
    );

    expect(state.driverTrip.status, DriverTripStatus.offline);
  });

  test('a heartbeat refused with 42501 flips the driver to Offline', () async {
    refuseWith = '42501';
    refuseFrom = 2; // going online succeeds, the first heartbeat is refused
    await rides.setDriverOnline(true);
    await settle();

    expect(heartbeats, hasLength(2));
    expect(state.driverTrip.status, DriverTripStatus.offline);
  });

  test(
    'a heartbeat that loses a race with dispatch (22023) keeps ticking',
    () async {
      refuseWith = '22023';
      refuseFrom = 2;
      await rides.setDriverOnline(true);
      await settle();

      expect(heartbeats, hasLength(2));
      expect(state.driverTrip.status, DriverTripStatus.available);
    },
  );

  test(
    'a completed trip sends no heartbeat until the driver closes it',
    () async {
      await rides.setDriverOnline(true);
      await settle();
      heartbeats.clear();
      state.driverTrip.status = DriverTripStatus.completed;

      await rides.publishLocationNow();

      expect(heartbeats, isEmpty);
    },
  );
}
