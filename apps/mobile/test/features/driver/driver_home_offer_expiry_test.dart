import 'dart:async';

import 'package:arangcada/app/shells/commuter_shell.dart';
import 'package:arangcada/core/widgets/app_tab_bar.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/app/theme/app_colors.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/ride_time_client.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/data/repositories/driver_documents_repository.dart';
import 'package:arangcada/data/repositories/notifications_repository.dart';
import 'package:arangcada/features/driver/driver_documents_card.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/core/geo/haversine.dart';
import 'package:arangcada/core/widgets/arang_ui.dart';
import 'package:arangcada/core/widgets/map/live_map_view.dart';
import 'package:arangcada/core/widgets/sheet_drag_handle.dart';
import 'package:arangcada/config/app_config.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/domain/models/app_notification.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/domain/state/driver_trip_state_machine.dart';
import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsAction;
import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart' show OneSequenceGestureRecognizer;
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Fredoka',
    )..addFont(rootBundle.load('assets/fonts/Fredoka-Variable.ttf'))).load();
  });
  testWidgets('live driver dashboard maps the device GPS while offline', (
    tester,
  ) async {
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'testdriver@example.com',
        displayName: 'Test Driver',
        role: DemoRole.driver,
      ),
    );
    final location = _DriverLocation();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          locationRepositoryProvider.overrideWithValue(location),
          notificationsRepositoryProvider.overrideWithValue(_NoNotifications()),
        ],
        child: MaterialApp(
          theme: AppTheme.current,
          home: const DriverHomeScreen(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Earnings & settlements'), findsOneWidget);
    expect(find.text('Saved places'), findsNothing);
    expect(find.text('Trip history'), findsNothing);
    expect(find.text('Know your fare'), findsNothing);
    // The unconfigured map contains its own scrollable fallback.
    await tester.scrollUntilVisible(
      find.byType(LiveMapView),
      200,
      scrollable: find.ancestor(
        of: find.text('Earnings & settlements'),
        matching: find.byType(Scrollable),
      ),
    );
    expect(location.requests, 1);
    expect(find.text('Live GPS'), findsOneWidget);
    expect(
      tester.widget<LiveMapView>(find.byType(LiveMapView)).center.latitude,
      14.2825,
    );
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('one gap separates documents and availability at ${scale}x', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = DemoState(
        initialUser: const DemoUser(
          email: 'driver@arangcada.demo',
          displayName: 'Test Driver',
          role: DemoRole.driver,
        ),
      );
      addTearDown(state.dispose);
      var needsPaperwork = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            driverRecordsProvider.overrideWith(
              (ref) async => needsPaperwork
                  ? const DriverRecords(status: 'pending_review', documents: [])
                  : null,
            ),
            notificationsRepositoryProvider.overrideWithValue(
              _NoNotifications(),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.current,
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const DriverHomeScreen(),
          ),
        ),
      );
      await tester.pump();
      for (final phase in [
        DriverTripStatus.offline,
        DriverTripStatus.available,
        DriverTripStatus.incoming,
      ]) {
        state.driverTrip.status = phase;
        state.driverChanged();
        await tester.pump();
        final card = find.descendant(
          of: find.byType(DriverDocumentsCard),
          matching: find.byType(InkWell),
        );
        final heading = find.text(
          phase == DriverTripStatus.offline
              ? 'Ready when you are.'
              : "You're online",
        );
        final gap = tester.getRect(heading).top - tester.getRect(card).bottom;
        expect(gap, inInclusiveRange(12, 20), reason: phase.name);
        final toggle = find.byType(Switch);
        expect(tester.getSize(toggle).height, greaterThanOrEqualTo(48));
        expect(
          tester.widget<Switch>(toggle).onChanged != null,
          phase != DriverTripStatus.incoming,
        );
        if (phase == DriverTripStatus.incoming) {
          expect(
            find.text('Respond to this request before changing availability.'),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      }
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DriverDocumentsCard)),
      );
      needsPaperwork = false;
      container.invalidate(driverRecordsProvider);
      await tester.pump();
      await tester.pump();
      expect(find.text('Upload documents'), findsNothing);
      final card = tester.getRect(find.byType(DriverDocumentsCard));
      expect(card.height, 0);
      expect(
        tester.getRect(find.text("You're online")).top - card.bottom,
        inInclusiveRange(12, 20),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('availability switch works at small width with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@arangcada.demo',
        displayName: 'Driver with a long name',
        role: DemoRole.driver,
      ),
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          notificationsRepositoryProvider.overrideWithValue(_NoNotifications()),
        ],
        child: MaterialApp(
          theme: AppTheme.current,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.5)),
            child: child!,
          ),
          home: const DriverHomeScreen(),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(state.driverTrip.isOnline, isTrue);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(state.driverTrip.isOnline, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('refused go-online shows one useful error for repeated taps', (
    tester,
  ) async {
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@example.test',
        displayName: 'Test Driver',
        role: DemoRole.driver,
      ),
    );
    final rides = _RefusedAvailability();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          locationRepositoryProvider.overrideWithValue(_DriverLocation()),
          liveRideRepositoryProvider.overrideWithValue(rides),
          notificationsRepositoryProvider.overrideWithValue(_NoNotifications()),
        ],
        child: MaterialApp(
          theme: AppTheme.current,
          home: const DriverHomeScreen(),
        ),
      ),
    );
    await tester.pump();
    final toggle = find.byType(Switch);
    const message =
        'Could not change availability. Check driver approval, GPS, and connection.';
    for (var i = 0; i < 2; i++) {
      await tester.tap(toggle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text(message), findsOneWidget);
      expect(state.driverTrip.isOnline, isFalse);
    }
    expect(rides.requests, 2);
    final host = ScaffoldMessenger.of(tester.element(toggle));
    host.showSnackBar(
      const SnackBar(content: Text('Separate important notice')),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('Separate important notice'), findsOneWidget);
    host.removeCurrentSnackBar();
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text(message), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final action in ['Accept', 'Decline']) {
    testWidgets('failed $action keeps the live offer ticking', (tester) async {
      final rides = _PendingOffer();
      await _showOffer(tester, rides);
      await tester.tap(find.text(action));
      await tester.pump();
      final opposite = action == 'Accept' ? 'Decline' : 'Accept';
      await tester.tap(find.text(opposite));
      await tester.pump();
      expect(rides.actions, [action]);
      rides.response.completeError(Exception('signal lost'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(rides.expireCalls, 1);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a fast phone can accept an open offer after a pause', (
    tester,
  ) async {
    var server = DateTime.now().toUtc().subtract(const Duration(minutes: 1));
    final rides = _PendingOffer()
      ..offer = {
        'id': 'fast-phone',
        'status': 'driver_assigned',
        'accept_by': server.add(const Duration(seconds: 25)).toIso8601String(),
      };
    await _showOffer(tester, rides, now: () => server);
    expect(find.text('25s'), findsOneWidget);
    server = server.add(const Duration(seconds: 18));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('7s'), findsOneWidget);
    expect(rides.expireCalls, 0);
    await tester.tap(find.text('Accept'));
    await tester.pump();
    expect(rides.actions, ['Accept']);
    rides.response.complete();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a replacement offer gets its own deadline', (tester) async {
    final rides = _PendingOffer();
    final state = await _showOffer(tester, rides);
    expect(find.text('0s'), findsOneWidget);
    rides.offer = _OpenOffer().activeTrip!;
    state.driverChanged();
    await tester.pump();
    expect(find.text('25s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(rides.expireCalls, 0);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (viewport, scale, withTabs, bottom) in const [
    (Size(360, 800), 1.0, false, 24.0),
    (Size(360, 800), 2.0, false, 24.0),
    (Size(320, 568), 2.0, false, 24.0),
    (Size(320, 568), 2.0, true, 24.0),
    (Size(320, 568), 2.0, true, 48.0),
  ]) {
    testWidgets(
      'route status and background warning remain above the driver sheet at ${viewport.width}dp ${scale}x tabs=$withTabs inset=$bottom',
      (tester) async {
        final originalDark = AppColors.dark;
        AppColors.dark = scale == 2;
        addTearDown(() => AppColors.dark = originalDark);
        // Run with a literal synthetic MAPTILER_KEY to exercise the actual
        // style-load timeout/Retry, but never construct a native map or
        // contact a tile provider in a widget test.
        final waitForStyle =
            AppConfig.isMapTilerConfigured && !AppConfig.isGoogleMapsConfigured;
        if (waitForStyle) {
          final original = ml.MapLibrePlatform.createInstance;
          ml.MapLibrePlatform.createInstance = () => _SilentStyleMap();
          addTearDown(() => ml.MapLibrePlatform.createInstance = original);
        }
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final state =
            DemoState(
                initialUser: const DemoUser(
                  email: 'driver@example.test',
                  displayName: 'Test Driver',
                  role: DemoRole.driver,
                ),
              )
              ..setDestination(DemoData.places.last)
              ..liveDriverLocation = DemoData.places.first.coordinate
              ..driverGpsForegroundOnly = true;
        state.driverTrip.status = DriverTripStatus.accepted;
        addTearDown(state.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              demoStateProvider.overrideWithValue(state),
              liveRideRepositoryProvider.overrideWithValue(_OpenOffer()),
              driverScreenAwakeProvider.overrideWithValue((_) async {}),
              notificationsRepositoryProvider.overrideWithValue(
                _NoNotifications(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.current,
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(
                  textScaler: TextScaler.linear(scale),
                  padding: EdgeInsets.only(top: 24, bottom: bottom),
                ),
                child: child!,
              ),
              home: withTabs
                  ? AdaptiveTabShell(
                      selectedIndex: 0,
                      onSelected: (_) {},
                      destinations: [
                        for (final label in [
                          'Home',
                          'Chat',
                          'Trips',
                          'Profile',
                        ])
                          AppTabDestination(
                            label: label,
                            icon: Icons.home_outlined,
                            selectedIcon: Icons.home,
                          ),
                      ],
                      body: const DriverHomeScreen(),
                    )
                  : const DriverHomeScreen(),
            ),
          ),
        );
        final warning = find.textContaining(
          RegExp('background GPS', caseSensitive: false),
        );
        for (final phase in [
          DriverTripStatus.accepted,
          DriverTripStatus.arrivedAtPickup,
          DriverTripStatus.inProgress,
        ]) {
          state.driverTrip.status = phase;
          state.driverChanged();
          await tester.pump();
          if (waitForStyle) await tester.pump(const Duration(seconds: 16));
          await tester.pump(); // resolve the measured pickup content height
          if (scale == 1 && phase != DriverTripStatus.inProgress) {
            final cancel = find.widgetWithText(TextButton, 'Cancel ride');
            expect(cancel.hitTestable(), findsOneWidget);
            final bottom = tester.getRect(cancel).bottom;
            expect(
              viewport.height - 24 - bottom,
              inInclusiveRange(0, 30),
              reason: 'The resting sheet should end after its actual actions',
            );
          }
          final handle = find.byType(SheetDragHandle);
          void check() {
            if (!AppConfig.isMapTilerConfigured &&
                !AppConfig.isGoogleMapsConfigured) {
              final fallback = find.text('Map unavailable');
              expect(
                fallback.hitTestable(),
                findsOneWidget,
                reason: phase.name,
              );
              expect(
                tester.getRect(fallback).bottom,
                lessThan(tester.getRect(warning).top),
              );
              expect(
                find.byTooltip('Center route'),
                findsNothing,
                reason: 'No renderer exists to recenter in this build',
              );
              expect(
                find.textContaining('MapTiler'),
                findsNothing,
                reason: 'Do not credit a basemap that is not configured',
              );
              expect(
                find.text('Retry'),
                findsNothing,
                reason: 'An unconfigured provider cannot be retried',
              );
            }
            if (waitForStyle) {
              final retry = find.byTooltip('Retry map');
              final credit = find.textContaining('routing: openrouteservice');
              final mapStatus = find.text('Map unavailable');
              expect(mapStatus.hitTestable(), findsOneWidget);
              expect(retry.hitTestable(), findsOneWidget);
              expect(credit.hitTestable(), findsOneWidget);
              expect(
                tester.widget<Text>(credit).data,
                contains('OpenStreetMap contributors'),
              );
              expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
              expect(tester.widget<Text>(credit).maxLines, isNull);
              expect(
                tester.getRect(credit).bottom,
                lessThan(tester.getRect(warning).top),
              );
              expect(
                tester.getRect(mapStatus).bottom,
                lessThan(tester.getRect(credit).top),
                reason:
                    '${phase.name}, ${viewport.width}dp: '
                    'warning ${tester.getRect(warning)}, '
                    'handle ${tester.getRect(handle)}, '
                    'initial snap ${tester.widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet)).initialChildSize}',
              );
              expect(
                tester.getRect(retry).bottom,
                lessThan(tester.getRect(credit).top),
              );
              expect(find.byTooltip('Center route'), findsOneWidget);
            }
            expect(warning.hitTestable(), findsOneWidget);
            expect(
              tester.widget<Text>(warning).semanticsLabel,
              'Keep ArangCada open. Background GPS is unavailable.',
            );
            expect(
              tester.getRect(warning).bottom,
              lessThan(tester.getRect(handle).top),
            );
            expect(
              tester.widget<Text>(warning).style!.fontSize,
              greaterThanOrEqualTo(14),
            );
            if (phase == DriverTripStatus.inProgress) {
              final alternate = find.byKey(const Key('sos-open-without-hold'));
              expect(alternate.hitTestable(), findsOneWidget);
              expect(
                find.byKey(const Key('sos-hold-target')).hitTestable(),
                findsOneWidget,
              );
              for (final action in [
                find.bySemanticsLabel('SOS, hold for 3 seconds'),
                alternate,
              ]) {
                expect(
                  tester
                      .getSemantics(action)
                      .getSemanticsData()
                      .hasAction(SemanticsAction.tap),
                  isTrue,
                );
              }
              if (withTabs) {
                expect(
                  tester.getRect(alternate).bottom,
                  lessThan(tester.getRect(find.byType(AppTabBar)).top),
                );
              }
            }
            expect(tester.takeException(), isNull);
          }

          check();
          await tester.tap(handle);
          await tester.pumpAndSettle();
          check();
          // One accessibility increment restores the intermediate snap. A
          // second tap would deliberately expand to the full-screen position.
          tester.widget<SheetDragHandle>(handle).onIncrease!();
          await tester.pumpAndSettle();
        }
        if (waitForStyle) {
          await tester.tap(find.byTooltip('Retry map'));
          await tester.pump();
          expect(find.byTooltip('Retry map'), findsNothing);
          expect(find.byType(CircularProgressIndicator), findsWidgets);
          await tester.pump(const Duration(seconds: 16));
          expect(find.byTooltip('Retry map'), findsOneWidget);
        }
        if (withTabs) {
          final handle = find.byType(SheetDragHandle);
          final tap = find.byKey(const Key('sos-open-without-hold'));
          final pinned = tester.getRect(tap);
          await tester.drag(handle, const Offset(0, -280));
          await tester.pumpAndSettle();
          final complete = find.widgetWithText(ArangButton, 'Complete Trip');
          final body = find.ancestor(
            of: complete,
            matching: find.byType(Scrollable),
          );
          await tester.scrollUntilVisible(
            complete,
            52,
            scrollable: body,
            maxScrolls: 40,
          );
          await tester.pumpAndSettle();
          expect(complete.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(complete).top,
            greaterThanOrEqualTo(tester.getRect(handle).bottom),
          );
          expect(
            tester.getRect(complete).bottom,
            lessThanOrEqualTo(tester.getRect(body).bottom + 0.01),
          );
          expect(tester.getRect(tap), pinned);
          expect(tap.hitTestable(), findsOneWidget);
        }
        state.driverGpsForegroundOnly = false;
        state.driverChanged();
        await tester.pump();
        expect(warning, findsNothing);
        expect(find.text('Maps'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('the active trip rests near its actions without moving SOS', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    final state = await _showOffer(tester, _PendingOffer());
    state.setDestination(DemoData.places.last);
    state.liveDriverLocation = DemoData.places.last.coordinate;
    state.driverTrip.status = DriverTripStatus.inProgress;
    state.driverChanged();
    await tester.pump();
    await tester.pump();

    final complete = find.widgetWithText(ArangButton, 'Complete Trip');
    final hold = find.byKey(const Key('sos-hold-target'));
    final tap = find.byKey(const Key('sos-open-without-hold'));
    final handle = find.byType(SheetDragHandle);
    final baseline = tester.getRect(hold);
    expect(complete.hitTestable(), findsOneWidget);
    expect(tap.hitTestable(), findsOneWidget);
    expect(800 - 24 - baseline.bottom, inInclusiveRange(0, 24));
    expect(
      baseline.top - tester.getRect(complete).bottom,
      inInclusiveRange(8, 36),
      reason: 'Unused space at rest belongs to the map, not above SOS',
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(handle);
      await tester.pumpAndSettle();
      expect(tester.getRect(hold), baseline);
      expect(tap.hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a live completion countdown disappears at its deadline', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 28);
    final state = await _showOffer(tester, _PendingOffer(), now: () => now);
    state.driverTrip.status = DriverTripStatus.inProgress;
    state.completionAvailableAt = now.add(const Duration(milliseconds: 1500));
    state.driverChanged();
    await tester.pump();
    expect(find.textContaining('passenger countdown 2s'), findsOneWidget);
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('passenger countdown 1s'), findsOneWidget);
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Destination reached'), findsNothing);
    expect(find.text('Complete Trip'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('clearing a live completion deadline stops its ticker', (
    tester,
  ) async {
    final state = await _showOffer(tester, _PendingOffer());
    state.driverTrip.status = DriverTripStatus.inProgress;
    state.completionAvailableAt = DateTime.now().add(
      const Duration(seconds: 30),
    );
    state.driverChanged();
    await tester.pump();
    state.completionAvailableAt = null;
    state.driverChanged();
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('Destination reached'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('expired offer retries server expiry after an early rejection', (
    tester,
  ) async {
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@test.example',
        displayName: 'Test Driver',
        role: DemoRole.driver,
      ),
    );
    state.driverTrip.status = DriverTripStatus.incoming;
    final rides = _ExpiringRide();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
          notificationsRepositoryProvider.overrideWithValue(_NoNotifications()),
        ],
        child: const MaterialApp(home: DriverHomeScreen()),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(rides.expireCalls, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(rides.expireCalls, 2);
  });

  testWidgets('new ride request shows the rider photo and rating cell', (
    tester,
  ) async {
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@test.example',
        displayName: 'Test Driver',
        role: DemoRole.driver,
      ),
    );
    state.driverTrip.status = DriverTripStatus.incoming;
    state.liveCommuterName = 'Rider Example';
    final asked = <String?>[];
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(_OpenOffer()),
          notificationsRepositoryProvider.overrideWithValue(_NoNotifications()),
          averageRatingProvider.overrideWith((ref, tripId) {
            asked.add(tripId);
            return (average: 4.6, total: 9);
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.current,
          home: const DriverHomeScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('New ride request'), findsOneWidget);
    expect(find.byKey(const Key('incoming-request-avatar')), findsOneWidget);
    final offerRating = find.descendant(
      of: find.byKey(const Key('incoming-request-avatar')),
      matching: find.text('4.6'),
    );
    expect(offerRating, findsOneWidget);
    expect(asked, contains('offer-trip'));
    final cell = tester.getRect(offerRating);
    final accept = tester.getRect(find.text('Accept'));
    expect(cell.bottom, lessThan(accept.top));
    expect(tester.takeException(), isNull);
  });
}

Future<DemoState> _showOffer(
  WidgetTester tester,
  _PendingOffer rides, {
  DateTime Function()? now,
}) async {
  final state = DemoState(
    initialUser: const DemoUser(
      email: 'driver@example.test',
      displayName: 'Test Driver',
      role: DemoRole.driver,
    ),
  );
  state.driverTrip.status = DriverTripStatus.incoming;
  addTearDown(state.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        demoStateProvider.overrideWithValue(state),
        if (now != null) rideNowProvider.overrideWithValue(now),
        liveRideRepositoryProvider.overrideWithValue(rides),
        notificationsRepositoryProvider.overrideWithValue(_NoNotifications()),
      ],
      child: MaterialApp(
        theme: AppTheme.current,
        home: const DriverHomeScreen(),
      ),
    ),
  );
  await tester.pump();
  return state;
}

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

class _PendingOffer extends _ExpiringRide {
  final actions = <String>[];
  final response = Completer<void>();
  Map<String, dynamic>? offer;

  @override
  Map<String, dynamic>? get activeTrip => offer ?? super.activeTrip;

  @override
  Future<void> acceptRide() {
    actions.add('Accept');
    return response.future;
  }

  @override
  Future<void> declineRide() {
    actions.add('Decline');
    return response.future;
  }
}

class _RefusedAvailability extends _ExpiringRide {
  int requests = 0;
  @override
  Future<LocationFix> readDriverFix({bool automatic = false}) =>
      _DriverLocation().currentLocation();
  @override
  Map<String, dynamic>? get activeTrip => null;
  @override
  Future<void> setDriverOnline(bool online) async {
    requests++;
    throw Exception('test refusal');
  }
}

class _DriverLocation implements LocationRepository {
  int requests = 0;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<LocationFix> currentLocation() async {
    requests++;
    return LocationFix(
      coordinate: const GeoCoordinate(latitude: 14.2825, longitude: 121.115),
      accuracyMeters: 12,
      timestamp: DateTime.now(),
    );
  }
}

class _ExpiringRide extends ChangeNotifier implements SupabaseRideRepository {
  int expireCalls = 0;

  @override
  Null get publishedGps => null;

  @override
  Map<String, dynamic>? get activeTrip => {
    'id': 'test-trip',
    'status': 'driver_assigned',
    'accept_by': '2020-01-01T00:00:00Z',
  };

  @override
  bool get heartbeatStale => false;

  @override
  Future<void> expireRide() async => expireCalls++;

  @override
  DateTime? offerSeenAt(String tripId) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoNotifications implements NotificationsRepository {
  @override
  List<AppNotificationRecord> history() => const [];

  @override
  Future<void> markRead(String id) async {}
}

class _OpenOffer extends _ExpiringRide {
  @override
  Map<String, dynamic>? get activeTrip => {
    'id': 'offer-trip',
    'status': 'driver_assigned',
    'accept_by': DateTime.now()
        .toUtc()
        .add(const Duration(seconds: 25))
        .toIso8601String(),
    'fare_estimate': 60,
    'system_fee': 0,
  };
}
