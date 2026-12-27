import 'dart:async';
import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/session.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter/material.dart';
import 'package:arangcada_admin/screens/safety_screen.dart';
import 'package:arangcada_admin/sos_ack_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// Deliberately release responses separately from submitting requests. The
// PostgreSQL harness in tool/ tests the lock; this tests the actual app client.
class _Repo extends Fake implements SupabaseAdminRepository {
  final calls = <(String, Completer<bool>)>[];
  final receiptReads = <String>[];
  @override
  Future<({String? actor, DateTime at})?> firstSosAck(
    String id,
    AdminSession session,
  ) async {
    receiptReads.add(id);
    return id == 'a'
        ? (actor: 'Operator A', at: DateTime.utc(2026, 1, 1, 0, 8).toLocal())
        : null;
  }

  final statuses = <String, ReportStatus>{
    'a': ReportStatus.newReport,
    'b': ReportStatus.newReport,
  };

  @override
  Future<bool> acknowledgeNewReport(String id) {
    final response = Completer<bool>();
    calls.add((id, response));
    return response.future;
  }

  @override
  Future<List<SafetyReport>> loadSafetyReports() async => [
    for (final row in statuses.entries)
      SafetyReport(
        id: row.key,
        rider: '',
        driver: '',
        toda: '',
        summary: '',
        status: row.value,
        created: DateTime.utc(2026),
        notes: const [],
      ),
  ];

  @override
  Future<AdminSnapshot> load(AdminSession session) async => AdminSnapshot(
    drivers: const [],
    reports: await loadSafetyReports(),
    complaints: const [],
    ratings: const [],
    fareClassClaims: const [],
    rides: const [],
    boundaries: const [],
  );

  @override
  void subscribe({
    required AdminSession session,
    required VoidCallback onDataChanged,
    required ValueChanged<String?> onSafetyInserted,
    required VoidCallback onSafetyRecovery,
    required ValueChanged<AvailabilityPatch> onAvailabilityChanged,
  }) {}

  @override
  Future<void> signOut() async {}
}

AdminSession session(String id, {AdminRole role = AdminRole.lgu}) =>
    AdminSession(name: id, role: role, userId: id, connected: true);

void main() {
  late _Repo server;
  setUp(() => server = _Repo());
  tearDown(() {
    auth.value = null;
    safetyFeedDown.value = false;
  });

  Future<(ProviderContainer, AdminController)> open(AdminSession s) async {
    final c = ProviderContainer(
      overrides: [adminRepositoryProvider.overrideWithValue(server)],
    );
    addTearDown(c.dispose);
    final controller = c.read(adminProvider.notifier);
    await controller.connect(s);
    await Future<void>.value();
    return (c, controller);
  }

  test(
    'two connected clients overlap; a duplicate click shares the pending request and a delayed winner cannot undo escalation',
    () async {
      final (c1, one) = await open(session('first'));
      final (_, two) = await open(session('second'));
      final first = one.acknowledgeNewReport('a');
      final duplicate = one.acknowledgeNewReport('a');
      final second = two.acknowledgeNewReport('a');
      expect(server.calls.map((c) => c.$1), ['a', 'a']);
      server.statuses['a'] = ReportStatus.acknowledged;
      server.calls[1].$2.complete(false);
      expect(await second, isFalse);
      // A different action arrived after the write but before its reply.
      server.statuses['a'] = ReportStatus.escalated;
      await one.sweepSafetyReports();
      server.calls[0].$2.complete(true);
      expect(await first, isTrue);
      expect(await duplicate, isTrue);
      expect(
        c1.read(adminProvider).reports.first.status,
        ReportStatus.escalated,
      );
    },
  );

  test(
    'a lost response can be retried without claiming the second press wrote anything',
    () async {
      final (_, one) = await open(session('first'));
      final first = one.acknowledgeNewReport('a');
      server.statuses['a'] = ReportStatus.acknowledged;
      server.calls.single.$2.completeError(TimeoutException('lost reply'));
      await expectLater(first, throwsA(isA<TimeoutException>()));
      final retry = one.acknowledgeNewReport('a');
      server.calls.last.$2.complete(false);
      expect(await retry, isFalse);
      expect(server.calls, hasLength(2));
    },
  );

  test(
    'one pending incident does not block another, and TODA cannot write',
    () async {
      final (_, one) = await open(session('lgu'));
      final (_, toda) = await open(session('toda', role: AdminRole.toda));
      await expectLater(toda.acknowledgeNewReport('a'), throwsStateError);
      final a = one.acknowledgeNewReport('a');
      final b = one.acknowledgeNewReport('b');
      expect(server.calls.map((c) => c.$1), ['a', 'b']);
      server.calls[1].$2.complete(true);
      expect(await b, isTrue);
      server.calls[0].$2.complete(false);
      expect(await a, isFalse);
    },
  );

  test(
    'old session completion cannot consume the new login’s pending acknowledgment',
    () async {
      final (_, one) = await open(session('before'));
      final old = one.acknowledgeNewReport('a');
      await one.disconnect();
      await one.connect(session('after'));
      final now = one.acknowledgeNewReport('a');
      expect(server.calls.length, 2);
      server.calls.first.$2.complete(false);
      await expectLater(old, throwsStateError);
      final duplicate = one.acknowledgeNewReport('a');
      expect(server.calls.length, 2);
      server.calls.last.$2.complete(true);
      expect(await now, isTrue);
      expect(await duplicate, isTrue);
    },
  );
  test('past a configured target is not the same as an escalated incident', () {
    final filed = DateTime.utc(2026);
    expect(
      ackWaitLabel(
        filed,
        filed.subtract(const Duration(hours: 1)),
        targetMinutes: 5,
      ),
      'Awaiting acknowledgment · 0m',
    );
    expect(
      ackWaitLabel(
        filed,
        filed.add(const Duration(minutes: 5)),
        targetMinutes: 5,
      ),
      'Overdue for acknowledgment · 5m',
    );
    expect(
      ackWaitLabel(
        filed,
        filed.add(const Duration(minutes: 65)),
        targetMinutes: 0,
      ),
      'Awaiting acknowledgment · 1h 5m',
    );
  });

  testWidgets(
    'first receipt uses the server time; no inference or audit requests for TODA',
    (tester) async {
      final lgu = session('lgu');
      final toda = session('toda', role: AdminRole.toda);
      final (c, _) = await open(lgu);
      final rows = await server.loadSafetyReports();
      Future<void> show(SafetyReport report, AdminSession viewer) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              home: SosAckStatus(report: report, session: viewer),
            ),
          ),
        );
        await tester.pump();
      }

      await show(rows[0], lgu);
      expect(find.textContaining('Awaiting acknowledgment'), findsOneWidget);
      expect(server.receiptReads, isEmpty);
      await show(rows[0].copyWith(status: ReportStatus.investigating), lgu);
      expect(
        find.textContaining('First acknowledgment: Operator A'),
        findsOneWidget,
      );
      expect(find.textContaining('after 8m'), findsOneWidget);
      await show(rows[1].copyWith(status: ReportStatus.escalated), lgu);
      expect(find.textContaining('Operator A'), findsNothing);
      expect(find.textContaining('First acknowledgment'), findsNothing);
      await show(rows[0].copyWith(status: ReportStatus.acknowledged), toda);
      expect(find.textContaining('Operator A'), findsNothing);
      expect(server.receiptReads, ['a', 'b']);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Safety detail uses guarded acknowledgment; false is not success or a downgrade',
    (tester) async {
      final s = session('lgu');
      final (c, _) = await open(s);
      auth.value = s;

      tester.view.physicalSize = const Size(1200, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: SafetyScreen())),
          ),
        ),
      );
      await tester.pump();
      final ack = find.widgetWithText(OutlinedButton, 'Acknowledge');
      await tester.ensureVisible(ack);
      await tester.tap(ack);
      await tester.pump();
      expect(server.calls.map((c) => c.$1), ['a']);
      server.statuses['a'] = ReportStatus.escalated;
      server.calls.single.$2.complete(false);
      await tester.pump();
      await tester.pump();
      expect(find.text('Already handled; no change was made.'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Acknowledge'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
