import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/session.dart';
import 'package:arangcada_admin/sos_alert.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:arangcada_admin/toda_marks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

SafetyReport _sos(
  String id, {
  ReportStatus status = ReportStatus.newReport,
  bool afterTrip = false,
}) => SafetyReport(
  afterTrip: afterTrip,
  id: id,
  rider: 'Ana Reyes',
  driver: 'Marco Cruz',
  toda: 'Demo TODA',
  summary: 'Help $id',
  status: status,
  created: DateTime(2026, 12, 18, 9),
  notes: const [],
  reporterRole: 'commuter',
  priority: 'critical',
  latitude: 14.21,
  longitude: 121.16,
);

class _Repository extends Fake implements SupabaseAdminRepository {
  List<SafetyReport> server = [];
  bool down = false;
  VoidCallback? changed;

  @override
  Future<List<SafetyReport>> loadSafetyReports() async =>
      down ? throw StateError('offline') : List.of(server);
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
  }) => changed = onDataChanged;
  @override
  Future<bool> acknowledgeNewReport(String reportId) async {
    if (down) throw StateError('offline');
    final written = server.any(
      (r) => r.id == reportId && r.status == ReportStatus.newReport,
    );
    server = [
      for (final report in server)
        report.id == reportId && report.status == ReportStatus.newReport
            ? report.copyWith(status: ReportStatus.acknowledged)
            : report,
    ];
    return written;
  }

  @override
  Future<({List<DriverInvite> invites, List<(String, String)> zones})>
  loadDriverInvites() async =>
      (invites: const <DriverInvite>[], zones: const <(String, String)>[]);
  @override
  void dispose() {}
}

const _lgu = AdminSession(
  name: 'LGU',
  role: AdminRole.lgu,
  userId: 'admin-1',
  connected: true,
);

void main() {
  late _Repository repository;
  setUp(() => repository = _Repository());
  tearDown(() {
    auth.value = null;
    safetyFeedDown.value = false;
  });

  Future<ProviderContainer> open(
    WidgetTester tester, {
    AdminSession session = _lgu,
    void Function(SafetyReport)? onShowOnMap,
  }) async {
    final container = ProviderContainer(
      overrides: [adminRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(adminProvider.notifier).connect(session);
    auth.value = session;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (_, child) =>
              SosAlertHost(onShowOnMap: onShowOnMap ?? (_) {}, child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const AlertDialog(title: Text('Driver')),
                ),
                child: const Text('Open driver'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('an SOS appears over an open dialog', (tester) async {
    await open(tester);
    await tester.tap(find.text('Open driver'));
    await tester.pumpAndSettle();
    expect(find.text('Driver'), findsOneWidget);
    repository.server = [_sos('a')];
    repository.changed!();
    await tester.pump();
    await tester.pump();
    expect(find.text('Help a').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an SOS sent after the trip alarms and says so', (tester) async {
    await open(tester);
    repository.server = [_sos('late', afterTrip: true), _sos('live')];
    repository.changed!();
    await tester.pump();
    await tester.pump();
    expect(find.text('Help late'), findsOneWidget);
    expect(find.text(afterTripSosNote), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('after_trip is read from the row and counts as content', () {
    final row = {
      'id': 'r1',
      'reporter_role': 'commuter',
      'reason': 'x',
      'status': 'new',
      'created_at': '2026-12-29T01:00:00Z',
      'after_trip': true,
    };
    final late = SafetyReport.fromRow(row);
    final live = SafetyReport.fromRow({...row, 'after_trip': false});
    expect(late.afterTrip, isTrue);
    expect(
      SafetyReport.fromRow({...row}..remove('after_trip')).afterTrip,
      isFalse,
    );
    expect(late.sameContentAs(live), isFalse);
    expect(late.copyWith(notes: const ['n']).afterTrip, isTrue);
  });

  testWidgets('one whose live event was missed appears with the next check', (
    tester,
  ) async {
    await open(tester);
    repository.server = [_sos('a')];
    await tester.pump(SosAlertHost.sweepEvery);
    await tester.pump();
    expect(find.text('Help a'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a lost connection is said, and the alert follows it', (
    tester,
  ) async {
    await open(tester);
    repository.down = true;
    await tester.pump(SosAlertHost.sweepEvery);
    await tester.pump();
    expect(find.textContaining('Connection lost'), findsOneWidget);
    repository
      ..down = false
      ..server = [_sos('a')];
    await tester.pump(SosAlertHost.sweepEvery);
    await tester.pump();
    expect(find.textContaining('Connection lost'), findsNothing);
    expect(find.text('Help a'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one that somebody else took up goes away with the next check', (
    tester,
  ) async {
    repository.server = [_sos('a')];
    await open(tester);
    expect(find.text('Help a'), findsOneWidget);
    repository.server = [_sos('a').copyWith(status: ReportStatus.escalated)];
    await tester.pump(SosAlertHost.sweepEvery);
    await tester.pump();
    expect(find.text('Help a'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('setting it aside keeps a bar until it is acknowledged', (
    tester,
  ) async {
    repository.server = [_sos('a'), _sos('b')];
    await open(tester);
    expect(find.text('Help a'), findsOneWidget);
    expect(find.text('1 more after this one'), findsOneWidget);
    await tester.tap(find.text('Set aside'));
    await tester.pump();
    expect(find.text('Help b'), findsOneWidget);
    await tester.tap(find.text('Set aside'));
    await tester.pump();
    expect(find.textContaining('2 SOS alerts are not'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.tap(find.text('Acknowledge'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Help a'), findsNothing);
    expect(repository.server.first.status, ReportStatus.acknowledged);
    expect(find.text('Help b'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an acknowledgement that did not save stays on screen', (
    tester,
  ) async {
    repository.server = [_sos('a')];
    await open(tester);
    repository.down = true;
    await tester.tap(find.text('Acknowledge'));
    await tester.pump();
    expect(find.text('Help a'), findsOneWidget);
    expect(find.textContaining('Not confirmed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a TODA administrator sees their own and changes nothing', (
    tester,
  ) async {
    repository.server = [_sos('a')];
    await open(
      tester,
      session: const AdminSession(
        name: 'TODA',
        role: AdminRole.toda,
        toda: 'Demo TODA',
        todaZoneId: 'zone',
        userId: 'admin-2',
        connected: true,
      ),
    );
    await tester.tap(find.text('I have seen this'));
    await tester.pump();
    expect(find.text('Help a'), findsNothing);
    expect(repository.server.single.status, ReportStatus.newReport);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the map button hands over the report', (tester) async {
    repository.server = [_sos('a')];
    SafetyReport? shown;
    await open(tester, onShowOnMap: (report) => shown = report);
    await tester.tap(find.text('Show on map'));
    await tester.pump();
    expect(shown?.id, 'a');
    expect(find.textContaining('1 SOS is not acknowledged'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('each TODA keeps one letter and color', () {
    final marks = TodaMark.forAll(['Crossing', 'Bañadero', 'Crossing', 'Real']);
    expect([for (final m in marks.values) m.letter], ['A', 'B', 'C']);
    expect({for (final m in marks.values) m.hex}, hasLength(3));
    expect(marks['Bañadero']!.hex, '#0b62b5');
  });
}
