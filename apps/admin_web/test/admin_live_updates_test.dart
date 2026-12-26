import 'dart:async';

import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/screens/safety_screen.dart';
import 'package:arangcada_admin/session.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const lgu = AdminSession(
  name: 'Fixture',
  userId: 'admin',
  role: AdminRole.lgu,
  connected: true,
);
const toda = AdminSession(
  name: 'Fixture',
  userId: 'admin',
  role: AdminRole.toda,
  toda: 'Fixture',
  todaZoneId: 'zone',
  connected: true,
);
final epoch = DateTime.now().toUtc().subtract(const Duration(days: 1));
final start = epoch.toIso8601String();

class _Channel extends Fake implements RealtimeChannel {
  final tables = <String, void Function(PostgresChangePayload)>{};
  final recent = DateTime.now().toUtc().subtract(const Duration(seconds: 15));
  late void Function(RealtimeSubscribeStatus, Object?) status;
  @override
  RealtimeChannel onPostgresChanges({
    required PostgresChangeEvent event,
    String? schema,
    String? table,
    PostgresChangeFilter? filter,
    List<PostgresChangeFilter>? filters,
    List<String>? select,
    required void Function(PostgresChangePayload) callback,
  }) {
    tables[table!] = callback;
    return this;
  }

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus, Object?)? callback,
    Duration? timeout,
  ]) {
    status = callback!;
    status(RealtimeSubscribeStatus.subscribed, null);
    return this;
  }

  void emit(
    String table, {
    int t = 1,
    PostgresChangeEvent event = PostgresChangeEvent.update,
    String id = 'driver',
    String zone = 'zone',
    bool online = true,
    int? seen,
    Duration deliveryDelay = Duration.zero,
  }) {
    final origin = recent.subtract(deliveryDelay);
    final at = origin.add(Duration(seconds: t));
    tables[table]!(
      PostgresChangePayload(
        schema: 'public',
        table: table,
        commitTimestamp: at,
        eventType: event,
        newRecord: event == PostgresChangeEvent.delete
            ? {}
            : {
                'driver_id': id,
                'toda_zone_id': zone,
                'is_online': online,
                'latitude': t.toDouble(),
                'longitude': 14.0,
                'updated_at': at.toIso8601String(),
                'last_seen_at': origin
                    .add(Duration(seconds: seen ?? t))
                    .toIso8601String(),
              },
        oldRecord: {'driver_id': id},
        errors: null,
      ),
    );
  }
}

class _Client extends Fake implements SupabaseClient {
  final events = _Channel();
  @override
  RealtimeChannel channel(
    String name, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) => events;
  @override
  Future<String> removeChannel(RealtimeChannel channel) async => 'ok';
}

class _Server extends SupabaseAdminRepository {
  _Server(this.api) : super(api);
  final _Client api;
  int loads = 0, headers = 0, transcripts = 0;
  final ids = <String, DateTime>{};
  Completer<void>? hold;
  final detailIds = <List<String>>[];
  @override
  Future<AdminSnapshot> load(AdminSession session) async {
    loads++;
    await hold?.future;
    return AdminSnapshot(
      drivers: [
        Driver.fromRow({
          'driver_id': 'driver',
          'toda_zone_id': 'zone',
          'availability_updated_at': start,
        }),
      ],
      rides: [
        Ride.fromRow({
          'id': 'ride',
          'driver_id': 'driver',
          'updated_at': start,
        }),
      ],
      complaints: const [],
      ratings: const [],
      fareClassClaims: const [],
      reports: const [],
      boundaries: const [],
    );
  }

  @override
  Future<({List<DriverInvite> invites, List<(String, String)> zones})>
  loadDriverInvites() async =>
      (invites: <DriverInvite>[], zones: <(String, String)>[]);
  @override
  Future<Map<String, DateTime>> loadReportedChatIndex(
    AdminSession session,
  ) async {
    headers++;
    return Map.of(ids);
  }

  @override
  Future<List<ReportedTripChat>> loadReportedChats(
    AdminSession session,
    List<String> requested,
  ) async {
    transcripts++;
    detailIds.add(List.of(requested));
    return [
      for (final entry in ids.entries.where((e) => requested.contains(e.key)))
        ReportedTripChat.fromRow({
          'id': entry.key,
          'created_at': entry.value.toIso8601String(),
          'consented_at': entry.value.toIso8601String(),
          'messages': [],
        }),
    ];
  }
}

void main() {
  test('ride age advances without loading again and cannot go negative', () {
    final ride = Ride.fromRow({'id': 'ride', 'requested_at': start});
    expect(ride.ageAt(epoch.subtract(const Duration(minutes: 1))), 0);
    expect(ride.ageAt(epoch.add(const Duration(minutes: 3))), 3);
  });
  late _Server server;
  late _Channel events;
  late ProviderContainer container;
  AdminState state() => container.read(adminProvider);
  Future<void> open(WidgetTester tester, [AdminSession session = lgu]) async {
    server = _Server(_Client());
    events = server.api.events;
    container = ProviderContainer(
      overrides: [adminRepositoryProvider.overrideWithValue(server)],
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await container.read(adminProvider.notifier).connect(session);
    await tester.pump();
  }

  void close() {
    server.dispose();
    container.dispose();
  }

  testWidgets(
    'bursts patch driver and ride together, reject old rows and key-only delete clears both pins',
    (tester) async {
      await open(tester);
      var redraws = 0;
      container.listen(adminProvider, (_, _) => redraws++);
      events.emit(
        'driver_availability',
        t: 5,
        event: PostgresChangeEvent.insert,
      );
      events.emit('driver_availability', t: 4);
      events.emit('driver_availability', t: 6);
      await tester.pump(const Duration(seconds: 1));
      expect(server.loads, 1);
      expect(redraws, 1);
      expect(state().drivers.single.latitude, 6);
      expect(state().drivers.single.online, isTrue);
      expect(state().rides.single.latitude, 6);
      events.emit('driver_availability', t: 5);
      await tester.pump(const Duration(seconds: 1));
      expect(state().rides.single.latitude, 6);
      events.emit(
        'driver_availability',
        t: 7,
        event: PostgresChangeEvent.delete,
      );
      await tester.pump(const Duration(seconds: 1));
      events.emit('driver_availability', t: 6);
      await tester.pump(const Duration(seconds: 1));
      expect(state().rides.single.latitude, isNull);
      expect(state().drivers.single.online, isFalse);
      expect(state().drivers.single.latitude, isNull);
      expect(server.loads, 1);
      close();
    },
  );
  testWidgets(
    'scope changes and unknown drivers coalesce into one scoped snapshot',
    (tester) async {
      await open(tester, toda);
      events.emit('driver_availability', id: 'unknown');
      events.emit('driver_availability', zone: 'outside');
      await tester.pump(const Duration(seconds: 1));
      expect(server.loads, 2);
      expect(state().drivers.single.latitude, isNull);
      close();
    },
  );
  testWidgets(
    'an availability flag without a fresh driver heartbeat defers to the server',
    (tester) async {
      await open(tester);
      events.emit('driver_availability', t: 500, seen: 1);
      await tester.pump(const Duration(seconds: 1));
      expect(server.loads, 2);
      expect(state().drivers.single.online, isFalse);
      close();
    },
  );
  testWidgets(
    'a heartbeat fresh at commit but delayed on arrival uses a snapshot',
    (tester) async {
      await open(tester);
      events.emit(
        'driver_availability',
        t: 5,
        deliveryDelay: const Duration(minutes: 10),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(state().drivers.single.online, isFalse);
      expect(state().drivers.single.latitude, isNull);
      expect(server.loads, 2);
      close();
    },
  );

  testWidgets('a snapshot in flight cannot rewind a newer heartbeat', (
    tester,
  ) async {
    await open(tester);
    server.hold = Completer();
    final load = container.read(adminProvider.notifier).refresh();
    events.emit('driver_availability', t: 12);
    await tester.pump(const Duration(seconds: 1));
    server.hold!.complete();
    await load;
    expect(state().drivers.single.latitude, 12);
    expect(state().rides.single.latitude, 12);
    close();
  });
  testWidgets(
    'continuous changes cannot defer reload past one second; SOS bypasses both queues',
    (tester) async {
      await open(tester);
      for (var i = 0; i < 10; i++) {
        events.emit('trips');
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(server.loads, 2);
      events.emit('trips');
      events.emit('driver_availability');
      events.emit('sos_reports', event: PostgresChangeEvent.insert);
      expect(state().unreadSafetyAlerts, 1);
      expect(server.loads, 3);
      await tester.pump(const Duration(milliseconds: 180));
      expect(server.loads, 3);
      close();
    },
  );
  testWidgets(
    'rejoin, focus and visible minute recover; hidden minutes do not load',
    (tester) async {
      await open(tester);
      events.status(RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();
      expect(server.loads, 2);
      await tester.pump(const Duration(seconds: 60));
      expect(server.loads, 3);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(minutes: 3));
      expect(server.loads, 3);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(server.loads, 4);
      close();
    },
  );
  testWidgets(
    'Safety reads only changed transcripts, at entry, on visible 30s ticks and on focus',
    (tester) async {
      await open(tester);
      auth.value = lgu;
      addTearDown(() => auth.value = null);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: SafetyScreen())),
          ),
        ),
      );
      await tester.pump();
      expect(server.headers, 1);
      expect(server.transcripts, 0);
      server.ids['first'] = epoch;
      await tester.pump(const Duration(seconds: 29));
      expect(server.headers, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(state().reportedChats.single.id, 'first');
      expect(server.transcripts, 1);
      await tester.pump(const Duration(seconds: 30));
      expect(server.headers, 3);
      expect(server.transcripts, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(minutes: 2));
      expect(server.headers, 3);
      server.ids.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(server.headers, 4);
      expect(state().reportedChats, isEmpty);
      await tester.pumpWidget(const SizedBox());
      close();
    },
  );
  testWidgets('a changed report window fetches only new or replaced rows', (
    tester,
  ) async {
    await open(tester);
    final ctrl = container.read(adminProvider.notifier);
    server.ids['a'] = epoch;
    await ctrl.refreshReportedChats(lgu);
    server.ids['b'] = epoch;
    await ctrl.refreshReportedChats(lgu);
    expect(server.detailIds, [
      ['a'],
      ['b'],
    ]);
    server.ids.remove('a');
    await ctrl.refreshReportedChats(lgu);
    expect(state().reportedChats.map((r) => r.id), ['b']);
    expect(server.detailIds, hasLength(2));
    server.ids['b'] = epoch.add(const Duration(seconds: 1));
    await ctrl.refreshReportedChats(lgu);
    expect(server.detailIds.last, ['b']);
    close();
  });

  testWidgets('TODA sessions never poll chat metadata or transcripts', (
    tester,
  ) async {
    await open(tester, toda);
    final controller = container.read(adminProvider.notifier);
    await expectLater(controller.refreshReportedChats(toda), throwsStateError);
    await controller.refreshReportedChats(lgu);
    expect(server.headers, 0);
    expect(server.transcripts, 0);
    close();
  });
}
