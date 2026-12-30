import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/session.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Race fix S1: a change made from an out-of-date screen is refused by the
// server; the admin site sends the version it saw, reloads and says so.
const _current = '2026-12-30T00:10:00.123456+00:00';

class _Repo extends Fake implements SupabaseAdminRepository {
  int loads = 0;
  final sent = <String?>[];

  void _check(String? expected) {
    sent.add(expected);
    if (expected != null && expected != _current) {
      throw const PostgrestException(
        message:
            'Another administrator changed this report. Check it again before you change it.',
        code: '22023',
      );
    }
  }

  @override
  Future<void> updateSafetyReport({
    required String reportId,
    required ReportStatus status,
    required String note,
    required AdminSession session,
    String? expectedUpdatedAt,
  }) async => _check(expectedUpdatedAt);

  @override
  Future<void> updateComplaint({
    required String complaintId,
    required ReportStatus status,
    required String note,
    String? expectedUpdatedAt,
  }) async => _check(expectedUpdatedAt);

  @override
  Future<List<SafetyReport>> loadSafetyReports() async => const [];

  @override
  Future<AdminSnapshot> load(AdminSession session) async {
    loads++;
    return const AdminSnapshot(
      drivers: [],
      reports: [],
      complaints: [],
      ratings: [],
      fareClassClaims: [],
      rides: [],
      boundaries: [],
    );
  }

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
  test('the raw server time is kept, microseconds included', () {
    final report = SafetyReport.fromRow({
      'id': 'r1',
      'status': 'escalated',
      'created_at': _current,
      'updated_at': _current,
    });
    expect(report.serverUpdatedAt, _current);
    expect(report.copyWith(notes: const ['n']).serverUpdatedAt, _current);
    final complaint = Complaint.fromRow({'id': 'c1', 'updated_at': _current});
    expect(complaint.serverUpdatedAt, _current);
    expect(complaint.copyWith(notes: const ['n']).serverUpdatedAt, _current);
  });

  test(
    'a stale change is refused, reloads and says why; a current one goes through',
    () async {
      final server = _Repo();
      final container = ProviderContainer(
        overrides: [adminRepositoryProvider.overrideWithValue(server)],
      );
      addTearDown(container.dispose);
      final controller = container.read(adminProvider.notifier);
      await controller.connect(
        const AdminSession(
          name: 'lgu',
          role: AdminRole.lgu,
          userId: 'lgu',
          connected: true,
        ),
      );
      final before = server.loads;
      await expectLater(
        controller.transitionReport(
          'r1',
          ReportStatus.investigating,
          'x',
          expectedUpdatedAt: '2026-12-30T00:09:00.000001+00:00',
        ),
        throwsA(
          isA<StaleReportException>().having(
            (e) => e.message,
            'message',
            startsWith('Another administrator changed'),
          ),
        ),
      );
      expect(server.loads, greaterThan(before), reason: 'the screen reloads');
      await expectLater(
        controller.transitionComplaint(
          'c1',
          ReportStatus.resolved,
          'x',
          expectedUpdatedAt: '2026-12-30T00:09:00+00:00',
        ),
        throwsA(isA<StaleReportException>()),
      );
      await controller.transitionReport(
        'r1',
        ReportStatus.investigating,
        'x',
        expectedUpdatedAt: _current,
      );
      expect(
        server.sent.last,
        _current,
        reason: 'sent exactly as the server wrote it',
      );
    },
  );
}
