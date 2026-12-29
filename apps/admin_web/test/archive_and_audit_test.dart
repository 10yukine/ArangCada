import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/screens/archive_screen.dart';
import 'package:arangcada_admin/screens/audit_log_screen.dart';
import 'package:arangcada_admin/session.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

final _now = DateTime(2026, 12, 26, 9, 5);
SafetyReport _sos(String id, ReportStatus status) => SafetyReport(
  id: id,
  toda: 'T',
  driver: 'Marco',
  rider: 'Ana',
  summary: 'Help $id',
  status: status,
  priority: 'high',
  created: _now,
  notes: const [],
);

class _Server extends Fake implements SupabaseAdminRepository {
  final put = <String>{};
  final asked = <String>[];
  Object? refusal;

  @override
  Future<List<SafetyReport>> loadSafetyReports() async => [
    _sos('a', ReportStatus.resolved),
    _sos('b', ReportStatus.resolved),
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
    archived: [
      for (final id in put)
        ArchivedRecord(
          kind: 'sos_report',
          id: id,
          title: 'SOS from Ana',
          toda: 'T',
          reason: 'Closed',
          archivedBy: 'LGU',
          archivedAt: _now,
          keepUntil: DateTime(2029, 12, 26),
        ),
    ],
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
  Future<({List<DriverInvite> invites, List<(String, String)> zones})>
  loadDriverInvites() async =>
      (invites: const <DriverInvite>[], zones: const <(String, String)>[]);
  @override
  void dispose() {}

  @override
  Future<void> archiveRecord(String kind, String id, String reason) async {
    if (refusal case final refusal?) throw refusal;
    put.add(id);
  }

  @override
  Future<void> restoreRecord(String kind, String id) async => put.remove(id);

  @override
  Future<List<AuditEntry>> loadAuditLog({
    String? kind,
    String search = '',
    ({DateTime at, String? id})? after,
  }) async {
    asked.add('$kind|$search|${after?.id}');
    final first = after == null;
    return [
      for (var i = 0; i < (first ? 50 : 1); i++)
        AuditEntry(
          id: '${first ? 'new' : 'old'}-$i',
          at: _now.subtract(Duration(minutes: first ? i : 500)),
          action: first ? 'account.signed_in' : 'ride.completed',
          actor: first ? 'Ana $i' : 'Marco',
          target: first ? null : 'Ana',
          detail: first ? 'browser' : 'T, PHP 45.00 cash',
        ),
    ];
  }
}

void main() {
  late _Server server;
  const session = AdminSession(
    name: 'LGU',
    role: AdminRole.lgu,
    connected: true,
    userId: 'lgu-1',
  );
  setUp(() => server = _Server());
  tearDown(() => auth.value = null);

  Future<ProviderContainer> open(WidgetTester tester, Widget screen) async {
    await tester.binding.setSurfaceSize(const Size(1400, 6000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: [adminRepositoryProvider.overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    await container.read(adminProvider.notifier).connect(session);
    auth.value = session;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: screen)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('an archived report leaves the list and can come back', (
    tester,
  ) async {
    final container = await open(
      tester,
      const Column(
        children: [
          ArchiveButton(kind: 'sos_report', id: 'a', title: 'SOS A'),
          ArchiveScreen(),
        ],
      ),
    );
    List<String> daily() => [
      for (final report in container.read(adminProvider).reports) report.id,
    ];
    expect(daily(), ['a', 'b']);
    await tester.tap(find.text('Archive').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Closed');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Archive'));
    await tester.pumpAndSettle();
    expect(daily(), ['b']);
    // The check for missed SOS alerts reads the reports again by itself.
    await container.read(adminProvider.notifier).sweepSafetyReports();
    expect(daily(), ['b']);
    expect(container.read(adminProvider).unreadSafetyAlerts, 0);
    expect(find.textContaining('Keep until Dec 26, 2029'), findsOneWidget);
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(daily(), ['a', 'b']);
  });

  testWidgets('says why the server refused', (tester) async {
    server.refusal = const PostgrestException(
      message: 'This driver is on a trip.',
      code: '55000',
    );
    await open(
      tester,
      const ArchiveButton(kind: 'driver', id: 'd', title: 'Marco'),
    );
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Left');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Archive'));
    await tester.pumpAndSettle();
    expect(find.text('This driver is on a trip.'), findsOneWidget);
  });

  testWidgets('the log reads in words, page after page', (tester) async {
    await open(tester, const AuditLogScreen());
    expect(find.text('Dec 26, 2026'), findsOneWidget);
    expect(find.text('Ana 0 signed in'), findsOneWidget);
    expect(find.text('In a browser'), findsNWidgets(50));
    await tester.tap(find.text('Show older'));
    await tester.pumpAndSettle();
    expect(find.text('Marco finished a trip with Ana'), findsOneWidget);
    expect(find.text('T, PHP 45.00 cash'), findsOneWidget);
    expect(find.text('Show older'), findsNothing);
    await tester.enterText(find.byType(TextField), 'ana');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(server.asked, ['null||null', 'null||new-49', 'null|ana|null']);
  });

  test('an action nobody wrote words for still reads', () {
    AuditEntry entry(String action, [String? target]) => AuditEntry(
      id: '1',
      at: _now,
      action: action,
      actor: 'Lea',
      target: target,
    );
    expect(
      auditSentence(entry('driver.new_thing', 'Ana')),
      'Lea driver new thing: Ana',
    );
    expect(
      auditSentence(entry('complaint.resolved', 'Ana')),
      'Lea marked a complaint resolved: Ana',
    );
    expect(auditSentence(entry('record.archived')), 'Lea archived a record');
  });

  test('retention lines read plainly and name the kind of record', () {
    AuditEntry entry(String action, {String? target, String? detail}) =>
        AuditEntry(
          id: '1',
          at: _now,
          action: action,
          actor: 'The system',
          target: target,
          detail: detail,
        );
    expect(
      auditSentence(entry('retention.run', detail: 'reports')),
      'The system deleted records past their keeping period',
    );
    expect(
      auditDetail(entry('retention.run', detail: 'reports')),
      'Safety reports and complaints',
    );
    expect(
      auditDetail(entry('retention.setting_changed', detail: 'location_data')),
      'Driver locations',
    );
    expect(
      auditSentence(
        entry('driver_document.retention_file_deleted', target: 'Marco'),
      ),
      'The system deleted an old document file past its keeping period of Marco',
    );
  });
}
