import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/main.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/screens/account_rules_panel.dart';
import 'package:arangcada_admin/screens/suspension_dialog.dart';
import 'package:arangcada_admin/session.dart';
import 'package:arangcada_admin/sign_in_limit.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/admin_fixture.dart';

class _Rules extends Fake implements SupabaseAdminRepository {
  AccountRules? saved;
  @override
  Future<AccountRules> loadAccountRules() async => const AccountRules(
    unpaidFareHours: 6,
    damageHours: 6,
    strikesToReview: 3,
  );
  @override
  Future<void> saveAccountRules(AccountRules rules) async => saved = rules;
}

class _RefusingLogin extends Fake implements SupabaseAdminRepository {
  int calls = 0;
  @override
  bool get hasSession => false;
  @override
  Future<AdminSession> signIn({
    required String email,
    required String password,
  }) async {
    calls++;
    throw const AuthException('Invalid', code: 'invalid_credentials');
  }
}

class _Expiring extends AdminController {
  @override
  AdminState build() => testAdminState().copyWith(
    drivers: [
      for (final (index, days) in [-1, 12, 90].indexed)
        Driver(
          id: 'driver-$index',
          name: 'Driver $index',
          toda: 'Calamba Poblacion TODA',
          phone: '',
          plate: '',
          status: DriverStatus.approved,
          documents: 3,
          enrollmentCode: '',
          updated: DateTime(2026),
          nextExpiry: DateTime(
            DateTime.now().year,
            DateTime.now().month,
            DateTime.now().day + days,
          ),
        ),
    ],
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => auth.value = null);

  Future<void> wide(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  testWidgets('a suspension needs a reason and can end by itself', (
    tester,
  ) async {
    await wide(tester);
    Suspension? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                chosen = await askForSuspension(context, 'Marco'),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> suspend(String length) async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(length));
      await tester.pump();
      await tester.tap(find.text('Suspend'));
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget); // no reason yet
      await tester.enterText(find.byType(TextField), ' Overcharging ');
      await tester.pump();
      await tester.tap(find.text('Suspend'));
      await tester.pumpAndSettle();
    }

    await suspend('7 days');
    expect(chosen!.reason, 'Overcharging');
    expect(chosen!.until!.difference(DateTime.now()).inHours, closeTo(168, 1));
    await suspend('Until lifted');
    expect(chosen!.until, isNull);
  });

  test('a report carries the answer and the pause it set off', () {
    final row = {
      'id': 'c1',
      'trip_id': 't1',
      'complainant_display_name': 'Marco',
      'respondent_display_name': 'Ana',
      'toda_name': 'T',
      'category': 'unpaid_fare',
      'description': '',
      'status': 'open',
      'admin_note': null,
      'created_at': '2026-12-26T00:00:00Z',
      'updated_at': '2026-12-26T00:00:00Z',
      'respondent_id': 'ana',
      'complaint_answers': {'statement': 'I paid in coins.'},
      'commuter_strikes': [
        {'status': 'standing', 'paused_until': '2026-12-26T06:00:00Z'},
      ],
    };
    final complaint = Complaint.fromRow(row);
    expect(complaint.answer, 'I paid in coins.');
    expect(complaint.pausedUntil!.toUtc().hour, 6);
    expect(complaint.strikeStands, isTrue);
    final plain = Complaint.fromRow({
      ...row,
      'complaint_answers': null,
      'commuter_strikes': <Object?>[],
    });
    expect((plain.answer, plain.pausedUntil), (null, null));
    expect(plain.strikeStands, isFalse);
  });

  testWidgets('papers about to run out ask for attention', (tester) async {
    await wide(tester);
    auth.value = const AdminSession(
      name: 'LGU',
      role: AdminRole.lgu,
      connected: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminProvider.overrideWith(_Expiring.new)],
        child: const AdminApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('2 drivers have a document'), findsOneWidget);
    expect(
      find.textContaining('Driver 0: expired, Driver 1: 12 days'),
      findsOneWidget,
    );
  });

  testWidgets('penalty settings refuse a pause over three days', (
    tester,
  ) async {
    await wide(tester);
    final repository = _Rules();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(home: Scaffold(body: AccountRulesPanel())),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '100');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(repository.saved, isNull);
    expect(find.textContaining('enter 0 to 72'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '12');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(repository.saved!.unpaidFareHours, 12);
    expect(repository.saved!.strikesToReview, 3);
  });

  test('the sign-in wait survives a reload and runs out', () async {
    var now = DateTime(2026, 12, 26, 9);
    final limit = SignInLimit(now: () => now);
    for (final left in [4, 3, 2, 1, 0]) {
      expect(limit.recordFailure(), left);
    }
    expect(limit.minutesLeft, 15);
    await pumpEventQueue();
    final reloaded = SignInLimit(now: () => now)
      ..load(await SharedPreferences.getInstance());
    expect(reloaded.minutesLeft, 15);
    now = now.add(const Duration(minutes: 15));
    expect(reloaded.minutesLeft, isNull);
    expect(reloaded.recordFailure(), 4);
  });

  testWidgets('the sixth sign-in is not sent', (tester) async {
    await wide(tester);
    signInLimit.clear();
    addTearDown(signInLimit.clear);
    final repository = _RefusingLogin();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextFormField).at(0), 'a@example.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'wrong');
    // Pressed again without retyping, as after a dropped connection.
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.text('Open console'));
      await tester.pumpAndSettle();
    }
    expect(repository.calls, 5);
    expect(find.textContaining('Try again in 15 minutes'), findsOneWidget);
  });
}
