import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/features/driver/driver_earnings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Rides extends ChangeNotifier implements SupabaseRideRepository {
  _Rides(this.trips, {this.server});

  @override
  List<Map<String, dynamic>> trips;

  /// What the server answers, or null when it can't be reached.
  DriverEarnings? server;
  int loads = 0;

  @override
  DriverEarnings? lastEarnings;

  @override
  Future<DriverEarnings> loadEarningsSummary({DateTime? now}) async {
    loads++;
    final answer = server;
    if (answer == null) throw StateError('offline');
    return lastEarnings = answer;
  }

  void replace(List<Map<String, dynamic>> rows) {
    trips = rows;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'earnings exclude retained system fees and ignore uncompleted trips',
    (tester) async {
      final state = DemoState(
        initialUser: const DemoUser(
          email: 'testdriver@example.com',
          displayName: 'Test Driver',
          role: DemoRole.driver,
        ),
      );
      final rides = _Rides([
        {
          'status': 'completed',
          'final_fare': 80,
          'system_fee': 5,
          'completed_at': DateTime.now().toUtc().toIso8601String(),
          'pickup_label': 'Cabuyao',
          'destination_label': 'Calamba',
        },
        {'status': 'in_progress', 'final_fare': 999},
      ]);
      addTearDown(state.dispose);
      addTearDown(rides.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(rides),
          ],
          child: MaterialApp(
            theme: AppTheme.current,
            home: const DriverEarningsScreen(),
          ),
        ),
      );

      expect(find.text('₱75.00'), findsNWidgets(3));
      expect(find.text('₱999.00'), findsNothing);
      expect(find.text('₱478.00'), findsNothing);
      expect(find.text('Cabuyao → Calamba'), findsOneWidget);
      expect(find.text('Digital payments'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  DemoState driver() => DemoState(
    initialUser: const DemoUser(
      email: 'testdriver@example.com',
      displayName: 'Test Driver',
      role: DemoRole.driver,
    ),
  );

  Future<void> show(WidgetTester tester, DemoState state, _Rides rides) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            liveRideRepositoryProvider.overrideWithValue(rides),
          ],
          child: MaterialApp(
            theme: AppTheme.current,
            home: const DriverEarningsScreen(),
          ),
        ),
      );

  Map<String, dynamic> completedTrip(String id, num fare) => {
    'id': id,
    'status': 'completed',
    'final_fare': fare,
    'system_fee': 0,
    'completed_at': DateTime.now().toUtc().toIso8601String(),
    'pickup_label': 'Pickup $id',
    'destination_label': 'Calamba',
  };

  testWidgets('server totals cover trips the phone no longer holds', (
    tester,
  ) async {
    final state = driver();
    final rides = _Rides(
      [completedTrip('a', 40)],
      server: const DriverEarnings(
        todayCentavos: 12000,
        todayTrips: 3,
        totalCentavos: 1234500,
        totalTrips: 600,
      ),
    );
    addTearDown(state.dispose);
    addTearDown(rides.dispose);
    await show(tester, state, rides);
    await tester.pump();

    expect(rides.loads, 1);
    expect(find.text('₱120.00'), findsOneWidget);
    expect(find.text('3 completed trips'), findsOneWidget);
    expect(find.text('₱12345.00'), findsOneWidget);
    // The recent list still comes from the trips the phone has.
    expect(find.text('Pickup a → Calamba'), findsOneWidget);
    expect(find.text('₱40.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a newly completed trip asks the server again', (tester) async {
    final state = driver();
    final rides = _Rides(
      [completedTrip('a', 40)],
      server: const DriverEarnings(
        todayCentavos: 4000,
        todayTrips: 1,
        totalCentavos: 4000,
        totalTrips: 1,
      ),
    );
    addTearDown(state.dispose);
    addTearDown(rides.dispose);
    await show(tester, state, rides);
    await tester.pump();
    expect(rides.loads, 1);

    // A GPS update that changes nothing about completed trips asks nothing.
    rides.replace([...rides.trips]);
    await tester.pump();
    expect(rides.loads, 1);

    rides.server = const DriverEarnings(
      todayCentavos: 9000,
      todayTrips: 2,
      totalCentavos: 9000,
      totalTrips: 2,
    );
    rides.replace([completedTrip('b', 50), ...rides.trips]);
    await tester.pump();
    await tester.pump();
    expect(rides.loads, 2);
    expect(find.text('₱90.00'), findsNWidgets(2));
    expect(find.text('2 completed trips'), findsOneWidget);
  });

  testWidgets('the last server totals show at once when the screen reopens', (
    tester,
  ) async {
    final state = driver();
    final rides = _Rides([completedTrip('a', 40)])
      ..lastEarnings = const DriverEarnings(
        todayCentavos: 7000,
        todayTrips: 2,
        totalCentavos: 50000,
        totalTrips: 9,
      );
    addTearDown(state.dispose);
    addTearDown(rides.dispose);
    await show(tester, state, rides);
    await tester.pump();
    // The server can't be reached now, so the earlier totals stay.
    expect(find.text('Last confirmed server totals'), findsOneWidget);
    expect(rides.loads, 1);
    expect(find.text('₱70.00'), findsOneWidget);
    expect(find.text('₱500.00'), findsOneWidget);
  });

  testWidgets('missing summary with no known trips does not show zero', (
    tester,
  ) async {
    final state = driver();
    final rides = _Rides([]);
    addTearDown(state.dispose);
    addTearDown(rides.dispose);
    await show(tester, state, rides);
    await tester.pumpAndSettle();

    expect(find.text('Server totals unavailable'), findsOneWidget);
    expect(find.text('Unavailable'), findsNWidgets(2));
    expect(find.textContaining('0 completed trips'), findsNothing);
    expect(find.text('All completed trips'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);

    rides.server = const DriverEarnings(
      todayCentavos: 0,
      todayTrips: 0,
      totalCentavos: 0,
      totalTrips: 0,
    );
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(rides.loads, 2);
    expect(find.text('Unavailable'), findsNothing);
    expect(find.text('All completed trips'), findsOneWidget);
    expect(find.text('0 completed trips'), findsOneWidget);
  });

  testWidgets('known trips are labeled partial until the server replies', (
    tester,
  ) async {
    final state = driver();
    final rides = _Rides([completedTrip('a', 40)]);
    addTearDown(state.dispose);
    addTearDown(rides.dispose);
    await show(tester, state, rides);
    await tester.pumpAndSettle();

    expect(find.text('Server totals unavailable'), findsOneWidget);
    expect(find.text('Available completed trips'), findsOneWidget);
    expect(find.text('All completed trips'), findsNothing);
    expect(find.text('Today (available trips)'), findsOneWidget);

    rides.server = const DriverEarnings(
      todayCentavos: 12000,
      todayTrips: 3,
      totalCentavos: 20000,
      totalTrips: 5,
    );
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(rides.loads, 2);
    expect(find.text('Server totals unavailable'), findsNothing);
    expect(find.text('Available completed trips'), findsNothing);
    expect(find.text('All completed trips'), findsOneWidget);
    expect(find.text('3 completed trips'), findsOneWidget);
  });
}
