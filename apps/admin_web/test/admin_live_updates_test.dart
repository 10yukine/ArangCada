import 'dart:async';
import 'dart:convert';

import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/screens/safety_screen.dart';
import 'package:arangcada_admin/session.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
                'id': id,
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
  int loads = 0, headers = 0, transcripts = 0, safetyReads = 0;
  List<SafetyReport> sos = [];
  Completer<List<SafetyReport>>? safetyHold;
  final ids = <String, DateTime>{};
  Completer<void>? hold;
  final detailIds = <List<String>>[];
  final unreadable = <String>{};
  @override
  Future<AdminSnapshot> load(AdminSession session) async {
    loads++;
    final reports = List<SafetyReport>.of(sos);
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
      reports: reports,
      boundaries: const [],
    );
  }

  @override
  Future<List<SafetyReport>> loadSafetyReports() async {
    safetyReads++;
    return safetyHold == null ? List.of(sos) : safetyHold!.future;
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
      for (final entry in ids.entries.where(
        (e) => requested.contains(e.key) && !unreadable.contains(e.key),
      ))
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

  SafetyReport report(String id) => SafetyReport.fromRow({
    'id': id,
    'status': 'new',
    'priority': 'critical',
    'toda_name': 'Fixture',
    'created_at': start,
  });

  testWidgets('a silently missed SOS is recovered on the next heartbeat', (
    tester,
  ) async {
    await open(tester);
    try {
      final controller = container.read(adminProvider.notifier);
      await controller.sweepSafetyReports(); // t=0
      expect(server.safetyReads, 1);
      await tester.pump(const Duration(seconds: 1));
      server.sos = [report('missed')]; // t=1, no realtime INSERT
      await tester.pump(const Duration(seconds: 3));
      events.emit('driver_availability'); // t=4, no rejoin or focus
      await tester.pump(const Duration(milliseconds: 179));
      expect(state().reports, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(state().reports.map((r) => r.id), ['missed']);
      expect(server.safetyReads, 2);
      expect(state().unreadSafetyAlerts, 1);
      // A delayed duplicate INSERT and the normal periodic sweep do not
      // announce a report that was already discovered by the small read.
      events.emit(
        'sos_reports',
        id: 'missed',
        event: PostgresChangeEvent.insert,
      );
      await controller.sweepSafetyReports();
      await tester.pump(const Duration(seconds: 1));
      expect(state().unreadSafetyAlerts, 1);
    } finally {
      final full = server.hold;
      if (full != null && !full.isCompleted) full.complete();
      final sweep = server.safetyHold;
      if (sweep != null && !sweep.isCompleted) sweep.complete([]);
      await tester.pump();
      close();
    }
  });

  testWidgets(
    'INSERT rings once and loads reports without waiting for the full snapshot',
    (tester) async {
      await open(tester);
      try {
        final hold = server.hold = Completer<void>();
        server.sos = [report('insert')];
        events.emit(
          'sos_reports',
          id: 'insert',
          event: PostgresChangeEvent.insert,
        );
        expect(state().unreadSafetyAlerts, 1);
        await tester.pump();
        expect(state().reports.map((r) => r.id), ['insert']);
        expect(state().unreadSafetyAlerts, 1);
        server.hold = null;
        hold.complete();
        await tester.pump();
        expect(state().unreadSafetyAlerts, 1);
      } finally {
        final full = server.hold;
        if (full != null && !full.isCompleted) full.complete();
        await tester.pump();
        close();
      }
    },
  );

  testWidgets('a full reload and delayed INSERT announce just once', (
    tester,
  ) async {
    await open(tester);
    try {
      server.sos = [report('reload')];
      events.emit('trips');
      await tester.pump(const Duration(milliseconds: 180));
      expect(state().reports.map((r) => r.id), ['reload']);
      expect(state().unreadSafetyAlerts, 1);
      events.emit(
        'sos_reports',
        id: 'reload',
        event: PostgresChangeEvent.insert,
      );
      await tester.pump();
      expect(state().unreadSafetyAlerts, 1);
    } finally {
      close();
    }
  });
  testWidgets('unchanged SOS rows on a heartbeat do not rebuild the console', (
    tester,
  ) async {
    await open(tester);
    try {
      final controller = container.read(adminProvider.notifier);
      server.sos = [report('already-known')];
      await controller.refresh();
      var rebuilds = 0;
      container.listen(adminProvider, (_, _) => rebuilds++);
      // A fresh object as returned by PostgREST, with identical fields.
      server.sos = [report('already-known')];
      events.emit('driver_availability');
      await tester.pump(const Duration(milliseconds: 180));
      expect(rebuilds, 0);
      await tester.pump(const Duration(milliseconds: 820));
      expect(rebuilds, 1); // one location patch
    } finally {
      close();
    }
  });

  testWidgets('an older full snapshot cannot clear a newer safety failure', (
    tester,
  ) async {
    await open(tester);
    try {
      final controller = container.read(adminProvider.notifier);
      final full = server.hold = Completer<void>();
      final snapshot = controller.refresh();
      final safety = server.safetyHold = Completer<List<SafetyReport>>();
      final sweep = controller.sweepSafetyReports();
      safety.completeError(StateError('fixture offline'));
      await sweep;
      expect(safetyFeedDown.value, isTrue);
      full.complete();
      server.hold = null;
      await snapshot;
      expect(safetyFeedDown.value, isTrue);
      server.safetyHold = null;
      await controller.sweepSafetyReports();
      expect(safetyFeedDown.value, isFalse);
    } finally {
      final full = server.hold;
      if (full != null && !full.isCompleted) full.complete();
      final sweep = server.safetyHold;
      if (sweep != null && !sweep.isCompleted) sweep.complete([]);
      await tester.pump();
      safetyFeedDown.value = false;
      close();
    }
  });
  testWidgets('continuous heartbeats cannot defer SOS recovery past 1s', (
    tester,
  ) async {
    await open(tester);
    try {
      server.sos = [report('missed')];
      for (var i = 0; i < 10; i++) {
        events.emit('driver_availability');
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(state().reports.map((r) => r.id), ['missed']);
      expect(server.safetyReads, 1);
    } finally {
      final full = server.hold;
      if (full != null && !full.isCompleted) full.complete();
      final sweep = server.safetyHold;
      if (sweep != null && !sweep.isCompleted) sweep.complete([]);
      await tester.pump();
      close();
    }
  });

  testWidgets('the slower full snapshot cannot erase a newly recovered SOS', (
    tester,
  ) async {
    await open(tester);
    try {
      server.hold = Completer();
      final snapshot = container.read(adminProvider.notifier).refresh();
      server.sos = [report('missed')];
      events.emit('driver_availability');
      await tester.pump(const Duration(milliseconds: 180));
      expect(state().reports.map((r) => r.id), ['missed']);
      final hold = server.hold!;
      server.hold = null;
      hold.complete();
      await snapshot;
      await tester.pump();
      expect(state().reports.map((r) => r.id), ['missed']);
      expect(state().unreadSafetyAlerts, 1);
      await tester.pump(const Duration(seconds: 1));
    } finally {
      final full = server.hold;
      if (full != null && !full.isCompleted) full.complete();
      final sweep = server.safetyHold;
      if (sweep != null && !sweep.isCompleted) sweep.complete([]);
      await tester.pump();
      close();
    }
  });

  testWidgets('a stalled periodic sweep cannot delay heartbeat SOS recovery', (
    tester,
  ) async {
    await open(tester);
    try {
      final controller = container.read(adminProvider.notifier);
      final hold = server.safetyHold = Completer<List<SafetyReport>>();
      final periodic = controller.sweepSafetyReports();
      expect(server.safetyReads, 1);
      // The original request has already sampled older data but its response
      // is stalled. A heartbeat after a silently missed INSERT must still
      // get a fresh answer at the old 180ms deadline.
      server.safetyHold = null;
      await tester.pump(const Duration(seconds: 1));
      server.sos = [report('missed')];
      await tester.pump(const Duration(seconds: 3));
      events.emit('driver_availability');
      await tester.pump(const Duration(milliseconds: 179));
      expect(state().reports, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(state().reports.map((r) => r.id), ['missed']);
      expect(state().unreadSafetyAlerts, 1);
      // The delayed, older response must not erase the new report.
      hold.complete([]);
      await periodic;
      await tester.pump(const Duration(seconds: 1));
      expect(state().reports.map((r) => r.id), ['missed']);
      expect(state().unreadSafetyAlerts, 1);
    } finally {
      final sweep = server.safetyHold;
      if (sweep != null && !sweep.isCompleted) sweep.complete([]);
      await tester.pump(const Duration(seconds: 15));
      close();
    }
  });
  testWidgets(
    'the independent periodic sweep can recover during a stalled heartbeat read',
    (tester) async {
      await open(tester);
      final hold = server.safetyHold = Completer<List<SafetyReport>>();
      try {
        final controller = container.read(adminProvider.notifier);
        events.emit('driver_availability');
        await tester.pump(const Duration(milliseconds: 180));
        expect(server.safetyReads, 1);
        server.safetyHold = null;
        server.sos = [report('missed')];
        await controller.sweepSafetyReports();
        expect(server.safetyReads, 2);
        expect(state().reports.map((r) => r.id), ['missed']);
        expect(state().unreadSafetyAlerts, 1);
        hold.complete([]);
        await tester.pump(const Duration(seconds: 1));
        expect(state().reports.map((r) => r.id), ['missed']);
        expect(state().unreadSafetyAlerts, 1);
      } finally {
        if (!hold.isCompleted) hold.complete([]);
        await tester.pump();
        close();
      }
    },
  );
  testWidgets('a heartbeat during a heartbeat sweep schedules one fresh read', (
    tester,
  ) async {
    await open(tester);
    try {
      final hold = server.safetyHold = Completer<List<SafetyReport>>();
      events.emit('driver_availability');
      await tester.pump(const Duration(milliseconds: 180));
      server.sos = [report('missed')];
      events.emit('driver_availability');
      await tester.pump(const Duration(milliseconds: 180));
      expect(server.safetyReads, 1); // no parallel sweeps
      server.safetyHold = null;
      hold.complete([]);
      await tester.pump();
      expect(server.safetyReads, 2);
      expect(state().reports.map((r) => r.id), ['missed']);
      await tester.pump(const Duration(seconds: 1));
    } finally {
      final full = server.hold;
      if (full != null && !full.isCompleted) full.complete();
      final sweep = server.safetyHold;
      if (sweep != null && !sweep.isCompleted) sweep.complete([]);
      await tester.pump();
      close();
    }
  });

  testWidgets('a recovered safety read cannot cross a session change', (
    tester,
  ) async {
    await open(tester);
    try {
      final controller = container.read(adminProvider.notifier);
      final hold = server.safetyHold = Completer<List<SafetyReport>>();
      final first = controller.sweepSafetyReports();
      events.emit('driver_availability');
      await tester.pump(const Duration(milliseconds: 180));
      server.safetyHold = null;
      await controller.connect(toda);
      await tester.pump();
      hold.complete([report('old-scope')]);
      await first;
      await tester.pump(const Duration(seconds: 1));
      expect(state().reports, isEmpty);
      expect(state().unreadSafetyAlerts, 0);
      expect(server.safetyReads, 2);
    } finally {
      final full = server.hold;
      if (full != null && !full.isCompleted) full.complete();
      final sweep = server.safetyHold;
      if (sweep != null && !sweep.isCompleted) sweep.complete([]);
      await tester.pump();
      close();
    }
  });

  test(
    'snapshot pins use the timestamp from the selected availability row',
    () async {
      final old = epoch.subtract(const Duration(minutes: 10));
      final client = SupabaseClient(
        'http://127.0.0.1:1',
        'local-placeholder',
        httpClient: MockClient((request) async {
          final endpoint = request.url.pathSegments.last;
          final rows = switch (endpoint) {
            'admin_list_drivers' => [
              {
                'driver_id': 'fresh-rpc',
                'latitude': 1,
                'longitude': 2,
                'updated_at': start,
              },
              {
                'driver_id': 'old-rpc',
                'latitude': 3,
                'longitude': 4,
                'updated_at': old.toIso8601String(),
              },
              {
                'driver_id': 'no-row',
                'latitude': 5,
                'longitude': 6,
                'updated_at': start,
              },
            ],
            'driver_availability' => [
              {
                'driver_id': 'fresh-rpc',
                'latitude': 14.0,
                'longitude': 121.0,
                'updated_at': old.toIso8601String(),
              },
              {
                'driver_id': 'old-rpc',
                'latitude': 14.1,
                'longitude': 121.1,
                'updated_at': start,
              },
            ],
            _ => [],
          };
          return http.Response(
            jsonEncode(rows),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final snapshot = await SupabaseAdminRepository(client).load(lgu);
      final drivers = {for (final d in snapshot.drivers) d.id: d};
      expect(drivers['fresh-rpc']!.latitude, 14.0);
      expect(drivers['fresh-rpc']!.updated.toUtc(), old);
      expect(drivers['old-rpc']!.latitude, 14.1);
      expect(drivers['old-rpc']!.updated.toUtc(), epoch);
      expect(drivers['no-row']!.latitude, isNull);
      expect(drivers['no-row']!.updated.toUtc(), epoch);
    },
  );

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
    'a busy city reloads at most once per gap and never drops the last change',
    (tester) async {
      await open(tester);
      final start = server.loads;
      // Ten seconds of trip changes, five a second.
      for (var i = 0; i < 50; i++) {
        events.emit('trips');
        await tester.pump(const Duration(milliseconds: 200));
      }
      final during = server.loads - start;
      // At 1 s each this was about ten snapshots; with the gap it is two or three.
      expect(during, inInclusiveRange(2, 3));
      await tester.pump(SupabaseAdminRepository.realtimeReloadGap);
      // The changes after the last snapshot are still loaded.
      expect(server.loads - start, during + 1);
      await tester.pump(SupabaseAdminRepository.realtimeReloadGap * 2);
      expect(server.loads - start, during + 1);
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

  testWidgets(
    'a reported chat whose transcript read returned no row is read again',
    (tester) async {
      await open(tester);
      final ctrl = container.read(adminProvider.notifier);
      server.ids['a'] = epoch;
      server.unreadable.add('a');
      await ctrl.refreshReportedChats(lgu);
      expect(state().reportedChats, isEmpty);
      server.unreadable.clear();
      await ctrl.refreshReportedChats(lgu);
      expect(server.detailIds, [
        ['a'],
        ['a'],
      ]);
      expect(state().reportedChats.map((r) => r.id), ['a']);
      close();
    },
  );

  testWidgets('a page that has not reported focus yet still polls', (
    tester,
  ) async {
    // Flutter web leaves lifecycleState null until the tab first loses
    // focus or visibility, so a freshly opened page reads as unknown.
    tester.binding.resetInternalState();
    expect(tester.binding.lifecycleState, isNull);
    var polls = 0;
    final poll = VisiblePoll(const Duration(seconds: 30), () => polls++);
    addTearDown(poll.dispose);
    expect(poll.visible, isTrue);
    await tester.pump(const Duration(seconds: 30));
    expect(polls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(poll.visible, isFalse);
    await tester.pump(const Duration(seconds: 60));
    expect(polls, 1);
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
