import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/remote/ride_time_client.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:go_router/go_router.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/account_rules_repository.dart';
import 'package:arangcada/features/profile/reports_and_blocks_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

class _Unavailable extends _Rules {
  bool offline = false;
  @override
  Future<List<ReportAboutMe>> reportsAboutMe() async {
    if (offline) throw Exception('timeout');
    throw const PostgrestException(
      message: 'internal rpc details',
      code: 'PGRST202',
    );
  }

  @override
  Future<List<BlockedPerson>> blockedPeople() async {
    if (offline) return blocked;
    throw const PostgrestException(
      message: 'internal table details',
      code: 'PGRST205',
    );
  }
}

class _Rules implements AccountRulesRepository {
  bool failAnswer = false;
  final answers = <String>[];
  List<BlockedPerson> blocked = [(id: 'd1', name: 'Marco Cruz')];

  @override
  Future<AverageRating?> averageRating(String? tripId) async => null;
  @override
  Future<List<ReportAboutMe>> reportsAboutMe() async => [
    ReportAboutMe(
      id: 'r1',
      tripAt: DateTime(2026, 12, 26, 9),
      category: 'unpaid_fare',
      closed: false,
      myAnswer: answers.firstOrNull,
      pausedUntil: DateTime(2026, 12, 26, 15, 30),
    ),
  ];
  @override
  Future<void> answer(String reportId, String statement) async {
    if (failAnswer) {
      throw const PostgrestException(message: 'private database info');
    }
    answers.add(statement);
  }

  @override
  Future<List<BlockedPerson>> blockedPeople() async => blocked;
  @override
  Future<void> unblock(String personId) async => blocked = [];
}

void main() {
  for (final mode in ['already expired', 'open', 'resume']) {
    testWidgets('a booking pause expires without hiding the report ($mode)', (
      tester,
    ) async {
      final deadline = DateTime(2026, 12, 26, 15, 30);
      var server = mode == 'already expired'
          ? deadline
          : deadline.subtract(const Duration(seconds: 5));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountRulesRepositoryProvider.overrideWithValue(_Rules()),
            rideNowProvider.overrideWithValue(() => server),
          ],
          child: const MaterialApp(home: ReportsAndBlocksScreen()),
        ),
      );
      await tester.pumpAndSettle();
      final pause = find.textContaining('Booking is paused until');
      if (mode != 'already expired') {
        expect(pause, findsOneWidget);
        server = deadline;
        if (mode == 'resume') {
          for (final phase in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(phase);
          }
        } else {
          await tester.pump(const Duration(seconds: 5));
        }
        await tester.pumpAndSettle();
      }
      expect(pause, findsNothing);
      expect(find.text('Dispute this report').hitTestable(), findsOneWidget);
      expect(find.text('Unblock').hitTestable(), findsOneWidget);
    });
  }

  for (final accessible in [false, true]) {
    testWidgets(
      'unblocking updates list, announcing only when needed ($accessible)',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountRulesRepositoryProvider.overrideWithValue(_Rules()),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(accessibleNavigation: accessible),
                child: child!,
              ),
              home: const ReportsAndBlocksScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Unblock'));
        await tester.tap(find.text('Unblock'));
        await tester.pumpAndSettle();
        expect(find.text('Marco Cruz'), findsNothing);
        expect(
          find.text('You unblocked Marco Cruz.'),
          accessible ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  for (final partial in [false, true]) {
    testWidgets('missing reports, blocks available: $partial', (tester) async {
      final rules = _Unavailable()..offline = partial;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [accountRulesRepositoryProvider.overrideWithValue(rules)],
          child: const MaterialApp(home: ReportsAndBlocksScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('internal'), findsNothing);
      expect(find.textContaining('Check your connection'), findsNothing);
      if (partial) {
        expect(find.text('Marco Cruz'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('No reports in the past year.'), findsNothing);
      } else {
        expect(find.text('View trips'), findsOneWidget);
        await tester.tap(find.text('Read safety guide'));
        await tester.pumpAndSettle();
        expect(find.textContaining('A report does not block'), findsOneWidget);
        await tester.ensureVisible(find.text('Done'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.text('Retry'), findsNothing);
      }
    });
  }

  for (final role in DemoRole.values) {
    testWidgets('trip lookup opens the correct history for $role', (
      tester,
    ) async {
      final state = DemoState(
        initialUser: DemoUser(
          email: 'demo@example.test',
          displayName: 'Sample',
          role: role,
        ),
      );
      addTearDown(state.dispose);
      final path = role == DemoRole.driver ? '/driver/trips' : '/trips';
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const ReportsAndBlocksScreen()),
          GoRoute(
            path: path,
            builder: (_, _) => const Scaffold(body: Text('Trip history')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            accountRulesRepositoryProvider.overrideWithValue(_Unavailable()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('View trips'));
      await tester.pumpAndSettle();
      expect(find.text('Trip history'), findsOneWidget);
    });
  }

  testWidgets(
    'a failed reply stays editable without showing database details',
    (tester) async {
      final rules = _Rules()..failAnswer = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [accountRulesRepositoryProvider.overrideWithValue(rules)],
          child: const MaterialApp(home: ReportsAndBlocksScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dispute this report'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '    ');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Send'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), 'My reply');
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(find.textContaining('private database'), findsNothing);
      expect(rules.answers, isEmpty);
      rules.failAnswer = false;
      await tester.tap(find.text('Dispute this report'));
      await tester.pumpAndSettle();
      expect(find.text('My reply'), findsOneWidget);
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(rules.answers, ['My reply']);
    },
  );

  testWidgets('a report can be disputed once and a block undone', (
    tester,
  ) async {
    final rules = _Rules();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountRulesRepositoryProvider.overrideWithValue(rules),
          rideNowProvider.overrideWithValue(() => DateTime(2026, 12, 26, 13)),
        ],
        child: const MaterialApp(home: ReportsAndBlocksScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Did not pay the fare'), findsOneWidget);
    expect(find.textContaining('2026-12-26, 3:30'), findsOneWidget);

    await tester.tap(find.text('Dispute this report'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'I paid in cash');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(rules.answers, ['I paid in cash']);
    expect(find.text('Dispute this report'), findsNothing);
    expect(find.text('You said: I paid in cash'), findsOneWidget);

    await tester.tap(find.text('Unblock'));
    await tester.pumpAndSettle();
    expect(find.text('Marco Cruz'), findsNothing);
    expect(find.textContaining('You unblocked'), findsNothing);
  });
}
