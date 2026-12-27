import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/features/trips/trips_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _trip(int n) => {
  'id': 't$n',
  'status': 'completed',
  'destination_label': 'Stop $n',
  'final_fare': 40,
  'requested_at': DateTime.utc(
    2026,
    12,
    1,
  ).add(Duration(hours: n)).toIso8601String(),
};

/// The server holds 120 trips, newest request first; the live list the
/// newest 50 of them.
class _Rides extends ChangeNotifier implements SupabaseRideRepository {
  final all = [for (var n = 120; n >= 1; n--) _trip(n)];
  final offsets = <int>[];

  @override
  List<Map<String, dynamic>> get trips => all.take(50).toList();

  @override
  Future<List<Map<String, dynamic>>> loadTripHistoryPage(int offset) async {
    offsets.add(offset);
    return all.skip(offset).take(30).toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('older trips load a page at a time until the oldest', (
    tester,
  ) async {
    final rides = _Rides();
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'test@example.invalid',
        displayName: 'Test',
        role: DemoRole.commuter,
      ),
    );
    addTearDown(state.dispose);
    addTearDown(rides.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
        ],
        child: MaterialApp(theme: AppTheme.current, home: const TripsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final more = find.text('Show older trips');
    await tester.scrollUntilVisible(more, 500);
    await tester.tap(more);
    await tester.pumpAndSettle();
    // The first page only repeats the live list, so a second one is read
    // and the press still brings older trips.
    expect(rides.offsets, [0, 30]);
    await tester.scrollUntilVisible(find.text('Stop 61'), 500);
    expect(find.text('Stop 61'), findsOneWidget);

    for (var press = 0; press < 3; press++) {
      await tester.scrollUntilVisible(find.text('Show older trips'), 500);
      await tester.tap(find.text('Show older trips'));
      await tester.pumpAndSettle();
    }
    expect(rides.offsets, [0, 30, 60, 90, 120]);
    await tester.scrollUntilVisible(find.text('Stop 1'), 500);
    expect(find.text('Stop 1'), findsOneWidget);
    expect(find.text('Show older trips'), findsNothing);
    // Each trip shows once, though pages and the live list overlap.
    expect(find.text('Stop 70'), findsNothing);
    await tester.scrollUntilVisible(find.text('Stop 70'), -500);
    expect(find.text('Stop 70'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short live list offers no older trips', (tester) async {
    final rides = _Rides()..all.removeRange(10, 120);
    final state = DemoState(
      initialUser: const DemoUser(
        email: 'test@example.invalid',
        displayName: 'Test',
        role: DemoRole.commuter,
      ),
    );
    addTearDown(state.dispose);
    addTearDown(rides.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          demoStateProvider.overrideWithValue(state),
          liveRideRepositoryProvider.overrideWithValue(rides),
        ],
        child: MaterialApp(theme: AppTheme.current, home: const TripsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show older trips'), findsNothing);
    expect(rides.offsets, isEmpty);
  });
}
