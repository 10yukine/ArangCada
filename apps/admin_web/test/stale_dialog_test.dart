import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/screens/safety_screen.dart';
import 'package:arangcada_admin/session.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Race fix S1 on the admin site: the note dialog is open while another
// administrator changes the same report and the list reloads. Confirming must
// send the version the dialog was opened on, so the server refuses it, and the
// refusal must be shown even if the panel was replaced.
const _v1 = '2026-12-30T00:10:00.123456+00:00';
const _v2 = '2026-12-30T00:11:00.654321+00:00';
const _stale =
    'Another administrator changed this report. Check it again before you change it.';

class _Repo extends Fake implements SupabaseAdminRepository {
  String reportVersion = _v1;
  ReportStatus reportStatus = ReportStatus.acknowledged;
  String complaintVersion = _v1;
  ReportStatus complaintStatus = ReportStatus.acknowledged;
  bool reportGoneAfterRefusal = false;
  bool _refused = false;
  final sentReport = <String?>[];
  final sentComplaint = <String?>[];

  void _check(String? expected, String current) {
    if (expected != null && expected != current) {
      _refused = true;
      throw const PostgrestException(message: _stale, code: '22023');
    }
  }

  @override
  Future<({String? actor, DateTime at})?> firstSosAck(
    String id,
    AdminSession session,
  ) async => null;

  @override
  Future<void> updateSafetyReport({
    required String reportId,
    required ReportStatus status,
    required String note,
    required AdminSession session,
    String? expectedUpdatedAt,
  }) async {
    sentReport.add(expectedUpdatedAt);
    _check(expectedUpdatedAt, reportVersion);
  }

  @override
  Future<void> updateComplaint({
    required String complaintId,
    required ReportStatus status,
    required String note,
    String? expectedUpdatedAt,
  }) async {
    sentComplaint.add(expectedUpdatedAt);
    _check(expectedUpdatedAt, complaintVersion);
  }

  @override
  Future<List<SafetyReport>> loadSafetyReports() async => [
    if (!(reportGoneAfterRefusal && _refused))
      SafetyReport(
        id: 'sos-1',
        rider: 'Rider',
        driver: 'Driver',
        toda: 'TODA',
        summary: 'Unsafe driving',
        status: reportStatus,
        created: DateTime.utc(2026, 12, 30),
        notes: const [],
        serverUpdatedAt: reportVersion,
      ),
  ];

  @override
  Future<AdminSnapshot> load(AdminSession session) async => AdminSnapshot(
    drivers: const [],
    reports: await loadSafetyReports(),
    complaints: [
      Complaint(
        id: 'c-1',
        tripId: 't-1',
        complainantName: 'Rider',
        complainantRole: 'commuter',
        respondentName: 'Driver',
        toda: 'TODA',
        category: 'overcharged',
        description: 'Charged too much',
        status: complaintStatus,
        created: DateTime.utc(2026, 12, 30),
        notes: const [],
        serverUpdatedAt: complaintVersion,
      ),
    ],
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

void main() {
  late _Repo server;
  late AdminController controller;

  Future<void> pumpScreen(WidgetTester tester) async {
    server = _Repo();
    final container = ProviderContainer(
      overrides: [adminRepositoryProvider.overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    controller = container.read(adminProvider.notifier);
    const session = AdminSession(
      name: 'lgu',
      role: AdminRole.lgu,
      userId: 'lgu',
      connected: true,
    );
    await controller.connect(session);
    auth.value = session;
    addTearDown(() => auth.value = null);
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: SafetyScreen())),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Another administrator escalates while the dialog is open; the list reloads.
  Future<void> otherAdminChangesReport(WidgetTester tester) async {
    server
      ..reportStatus = ReportStatus.escalated
      ..reportVersion = _v2;
    await controller.refresh();
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'SOS: a reload while the note dialog is open still sends the old version',
    (tester) async {
      await pumpScreen(tester);
      final investigate = find.widgetWithText(OutlinedButton, 'Investigate');
      await tester.ensureVisible(investigate);
      await tester.tap(investigate);
      await tester.pumpAndSettle();
      await otherAdminChangesReport(tester);
      await confirm(tester);
      expect(server.sentReport, [_v1]);
      expect(find.text(_stale), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('SOS: the refusal is shown even when the panel goes away', (
    tester,
  ) async {
    await pumpScreen(tester);
    server.reportGoneAfterRefusal = true;
    final investigate = find.widgetWithText(OutlinedButton, 'Investigate');
    await tester.ensureVisible(investigate);
    await tester.tap(investigate);
    await tester.pumpAndSettle();
    await otherAdminChangesReport(tester);
    await confirm(tester);
    expect(server.sentReport, [_v1]);
    expect(find.text('Investigate'), findsNothing, reason: 'panel replaced');
    expect(find.text(_stale), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'complaint: a reload while the note dialog is open still sends the old version',
    (tester) async {
      await pumpScreen(tester);
      final tile = find.text('Rider about Driver').first;
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      final investigate = find
          .descendant(
            of: find.byType(Dialog),
            matching: find.widgetWithText(OutlinedButton, 'Investigate'),
          )
          .first;
      await tester.tap(investigate);
      await tester.pumpAndSettle();
      server
        ..complaintStatus = ReportStatus.escalated
        ..complaintVersion = _v2;
      await controller.refresh();
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(server.sentComplaint, [_v1]);
      expect(find.text(_stale), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
