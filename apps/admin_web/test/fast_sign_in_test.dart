import 'dart:async';

import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _snapshot = AdminSnapshot(
  drivers: [],
  reports: [],
  complaints: [],
  ratings: [],
  fareClassClaims: [],
  rides: [],
  boundaries: [],
);

class _Repository extends Fake implements SupabaseAdminRepository {
  Future<AdminSnapshot> Function() onLoad = () async => _snapshot;
  bool subscribed = false;
  int chatLoads = 0;

  @override
  Future<AdminSnapshot> load(AdminSession session) => onLoad();
  @override
  void subscribe({
    required AdminSession session,
    required VoidCallback onDataChanged,
    required ValueChanged<String?> onSafetyInserted,
    required VoidCallback onSafetyRecovery,
    required ValueChanged<AvailabilityPatch> onAvailabilityChanged,
  }) => subscribed = true;
  @override
  Future<Map<String, DateTime>> loadReportedChatIndex(
    AdminSession session,
  ) async => {'report': DateTime.utc(2026)};
  @override
  Future<List<ReportedTripChat>> loadReportedChats(
    AdminSession session,
    List<String> ids,
  ) async {
    chatLoads++;
    return const [];
  }

  @override
  Future<({String id, String path})> uploadDriverDocument({
    required String driverId,
    required String documentType,
    required Uint8List bytes,
    required String fileExtension,
    required String contentType,
  }) async => (id: 'doc', path: 'driver/doc.jpg');
  @override
  void dispose() {}
}

const _session = AdminSession(
  name: 'LGU',
  role: AdminRole.lgu,
  userId: 'admin-1',
  connected: true,
);

void main() {
  late _Repository repository;
  late ProviderContainer container;
  setUp(() {
    repository = _Repository();
    container = ProviderContainer(
      overrides: [adminRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
  });

  test('the console opens without waiting for its records', () async {
    final records = Completer<AdminSnapshot>();
    repository.onLoad = () => records.future;
    await container.read(adminProvider.notifier).connect(_session);
    expect(container.read(adminProvider).loading, isTrue);
    expect(repository.subscribed, isTrue, reason: 'alerts from the start');
    records.complete(_snapshot);
    await pumpEventQueue();
    expect(container.read(adminProvider).loading, isFalse);
  });

  test(
    'a first load that fails is a connection error, not a sign-in error',
    () {
      repository.onLoad = () async => throw StateError('one query failed');
      return expectLater(
        container.read(adminProvider.notifier).connect(_session).then((
          _,
        ) async {
          await pumpEventQueue();
          return container.read(adminProvider).connectionError;
        }),
        completion(isNotNull),
      );
    },
  );

  test(
    'a saved upload is not called a failure when the reload fails',
    () async {
      final controller = container.read(adminProvider.notifier);
      await controller.connect(_session);
      await pumpEventQueue();
      repository.onLoad = () async => throw StateError('reload failed');
      await controller.uploadDriverDocument(
        driverId: 'driver-1',
        documentType: 'or_cr',
        bytes: Uint8List(1),
        fileExtension: 'pdf',
        contentType: 'application/pdf',
      );
      expect(container.read(adminProvider).connectionError, isNotNull);
    },
  );

  test('a new profile photo does not stop the on-demand lists', () async {
    final controller = container.read(adminProvider.notifier);
    await controller.connect(_session);
    await controller.refreshReportedChats(
      _session.withAvatarUrl('https://example.test/photo'),
    );
    expect(repository.chatLoads, 1);
  });
}
