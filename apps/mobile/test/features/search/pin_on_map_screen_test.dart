import 'package:arangcada/config/app_config.dart';
import 'package:arangcada/core/geo/haversine.dart';
import 'package:arangcada/core/widgets/map/live_map_view.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/geocoding_repository.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/features/search/pin_on_map_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Geocoder implements GeocodingRepository {
  @override
  Future<List<GeocodedPlace>> search(String query) async => [];

  final reversed = <GeoCoordinate>[];

  @override
  Future<GeocodedPlace?> reverse(GeoCoordinate coordinate) async {
    reversed.add(coordinate);
    return const GeocodedPlace(
      id: 'street',
      name: 'Burgos Street',
      context: 'Calamba',
      coordinate: null,
    );
  }

  @override
  Future<GeoCoordinate?> locate(GeocodedPlace place) async => place.coordinate;

  @override
  Future<GeocodedPlace?> refresh(String placeId) async => null;
}

void main() {
  testWidgets('map pin returns a place without changing booking locations', (
    tester,
  ) async {
    final state = DemoState();
    addTearDown(state.dispose);
    DemoPlace? picked;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          geocodingRepositoryProvider.overrideWithValue(_Geocoder()),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  picked = await Navigator.of(context).push<DemoPlace>(
                    MaterialPageRoute(builder: (_) => const PinOnMapScreen()),
                  );
                },
                child: const Text('Open map'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open map'));
    await tester.pumpAndSettle();

    const coordinate = GeoCoordinate(latitude: 14.21, longitude: 121.16);
    final map = tester.widget<LiveMapView>(find.byType(LiveMapView));
    map.onMapTap!(coordinate);
    await tester.pump();
    await tester.tap(find.text('Use this location'));
    await tester.pumpAndSettle();

    expect(picked?.coordinate, coordinate);
    expect(state.pickup, DemoData.calambaCrossing);
    expect(state.destination, isNull);
  });

  testWidgets('map fallback and pin confirmation fit at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = DemoState();
    final geocoder = _Geocoder();
    addTearDown(state.dispose);
    DemoPlace? picked;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          geocodingRepositoryProvider.overrideWithValue(geocoder),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  picked = await Navigator.of(context).push<DemoPlace>(
                    MaterialPageRoute(builder: (_) => const PinOnMapScreen()),
                  );
                },
                child: const Text('Open map'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open map'));
    await tester.pumpAndSettle();
    // The no-key run exercises the fallback. CI's dummy map defines
    // instead exercise the configured-map widget without a real API.
    if (!AppConfig.isGoogleMapsConfigured && !AppConfig.isMapTilerConfigured) {
      expect(find.text('Map unavailable'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);

    // Native map callback remains mocked; no real location/API call.
    const coordinate = GeoCoordinate(latitude: 14.21, longitude: 121.16);
    tester.widget<LiveMapView>(find.byType(LiveMapView)).onMapTap!(coordinate);
    await tester.pumpAndSettle();
    final confirm = find.text('Use this location');
    expect(confirm.hitTestable(), findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(picked?.coordinate, coordinate);
    expect(geocoder.reversed, [coordinate]);
    expect(tester.takeException(), isNull);
  });

  // A search result left where it is stays that result, Google identity
  // included, and its coordinate is sent to no other map service. Only a pin
  // the rider moved is the rider's own point.
  testWidgets(
    'a result left in place stays that result; a moved pin does not',
    (tester) async {
      final state = DemoState();
      addTearDown(state.dispose);
      final geocoder = _Geocoder();
      const found = GeoCoordinate(latitude: 14.2046, longitude: 121.1553);
      DemoPlace? picked;
      Future<void> open() async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              demoStateProvider.overrideWithValue(state),
              geocodingRepositoryProvider.overrideWithValue(geocoder),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      picked = await Navigator.of(context).push<DemoPlace>(
                        MaterialPageRoute(
                          builder: (_) => const PinOnMapScreen(
                            suggested: DemoPlace(
                              id: 'google:p1',
                              name: 'SM City Calamba',
                              address: 'National Highway',
                              coordinate: found,
                              riderText: 'sm calamba',
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open map'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open map'));
        await tester.pumpAndSettle();
      }

      // Confirmed where it is: the rider's words, no lookup anywhere.
      await open();
      expect(find.text('Confirm location'), findsOneWidget);
      expect(find.text('SM City Calamba'), findsOneWidget);
      await tester.tap(find.text('Use this location'));
      await tester.pumpAndSettle();
      expect(picked!.coordinate, found);
      expect(picked!.id, 'google:p1');
      expect(picked!.riderText, 'sm calamba');
      expect(geocoder.reversed, isEmpty);

      // Moved: the rider's own point is what gets looked up and named.
      await open();
      const moved = GeoCoordinate(latitude: 14.2050, longitude: 121.1560);
      tester.widget<LiveMapView>(find.byType(LiveMapView)).onMapTap!(moved);
      await tester.pump();
      await tester.tap(find.text('Use this location'));
      await tester.pumpAndSettle();
      expect(picked!.coordinate, moved);
      expect(picked!.id, startsWith('pin-'));
      expect(picked!.riderText, isNull);
      expect(picked!.name, 'Burgos Street');
      expect(geocoder.reversed, [moved]);
    },
  );

  test('clampToRadius keeps near points and pulls far ones to the edge', () {
    const anchor = GeoCoordinate(latitude: 14.2085, longitude: 121.1555);
    const near = GeoCoordinate(latitude: 14.2088, longitude: 121.1556);
    expect(clampToRadius(anchor, near, 100), near);

    const far = GeoCoordinate(latitude: 14.2185, longitude: 121.1655);
    final clamped = clampToRadius(anchor, far, 100);
    expect(haversineDistanceMeters(anchor, clamped), closeTo(100, 1));
  });

  testWidgets('pickup adjustment starts at GPS and cannot leave 100 m', (
    tester,
  ) async {
    final state = DemoState();
    addTearDown(state.dispose);
    const anchor = GeoCoordinate(latitude: 14.2085, longitude: 121.1555);
    DemoPlace? picked;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          geocodingRepositoryProvider.overrideWithValue(_Geocoder()),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  picked = await Navigator.of(context).push<DemoPlace>(
                    MaterialPageRoute(
                      builder: (_) =>
                          const PinOnMapScreen(pickupAnchor: anchor),
                    ),
                  );
                },
                child: const Text('Adjust'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Adjust'));
    await tester.pumpAndSettle();

    expect(find.text('Adjust pickup'), findsOneWidget);
    final map = tester.widget<LiveMapView>(find.byType(LiveMapView));
    // Street level, so the 100 m leash is big enough to aim within.
    expect(map.zoom, 18);
    // The chosen pin can be dragged; the GPS dot cannot.
    expect(map.markers.map((m) => m.draggable), [false, true]);
    // Pins can be moved again and again, not just once.
    map.onMapTap!(const GeoCoordinate(latitude: 14.2112, longitude: 121.1652));
    await tester.pump();
    // A tap about 1.5 km away lands on the 100 m edge instead.
    tester.widget<LiveMapView>(find.byType(LiveMapView)).onMapTap!(
      const GeoCoordinate(latitude: 14.2185, longitude: 121.1655),
    );
    await tester.pump();
    await tester.tap(find.text('Set pickup here'));
    await tester.pumpAndSettle();

    expect(picked?.id, adjustedPickupId);
    expect(
      haversineDistanceMeters(anchor, picked!.coordinate),
      lessThanOrEqualTo(pickupAdjustRadiusMeters + 0.5),
    );
    // The screen hands the place back; it never edits the booking itself.
    expect(state.destination, isNull);
  });
}
