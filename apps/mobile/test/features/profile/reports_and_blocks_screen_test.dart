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
  Future<void> answer(String reportId, String statement) async =>
      answers.add(statement);
  @override
  Future<List<BlockedPerson>> blockedPeople() async => blocked;
  @override
  Future<void> unblock(String personId) async => blocked = [];
}

void main() {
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
        expect(find.text('Nobody has reported you.'), findsNothing);
      } else {
        expect(find.text('Reports and blocks unavailable'), findsOneWidget);
        expect(find.text('Retry'), findsNothing);
      }
    });
  }

  testWidgets('a report can be disputed once and a block undone', (
    tester,
  ) async {
    final rules = _Rules();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [accountRulesRepositoryProvider.overrideWithValue(rules)],
        child: const MaterialApp(home: ReportsAndBlocksScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Did not pay the fare'), findsOneWidget);
    expect(find.textContaining('2026-12-26, 3:30'), findsOneWidget);

    await tester.tap(find.text('Dispute this report'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'I paid in cash');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(rules.answers, ['I paid in cash']);
    expect(find.text('Dispute this report'), findsNothing);
    expect(find.text('You said: I paid in cash'), findsOneWidget);

    await tester.tap(find.text('Unblock'));
    await tester.pumpAndSettle();
    expect(find.text('Marco Cruz'), findsNothing);
  });
}
