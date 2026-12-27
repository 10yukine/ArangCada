import 'dart:async';
import 'dart:convert';

import 'package:arangcada/data/remote/supabase_chat_repository.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef Row = Map<String, dynamic>;

Row trip(String id, [String status = 'completed']) => {
  'id': id,
  'status': status,
  'rider_id': 'me',
  'driver_id': 'driver',
  'completed_at': DateTime.now().toUtc().toIso8601String(),
};

Row message(String id, String tripId, int minute, {String sender = 'driver'}) =>
    {
      'id': id,
      'trip_id': tripId,
      'sender_id': sender,
      'body': id,
      'created_at': DateTime.utc(2026, 1, 1, 0, minute).toIso8601String(),
    };

List<String> _tripIds(String filter) =>
    (jsonDecode('[${filter.substring(4, filter.length - 1)}]') as List)
        .cast<String>();

class _Rides extends ChangeNotifier implements SupabaseRideRepository {
  @override
  List<Row> trips = [];
  void replace(List<Row> value) {
    trips = value;
    notifyListeners();
  }

  /// What the server's 30-day read returns.
  List<Row> recent = [];
  int recentReads = 0;
  @override
  Future<List<Row>> loadRecentTrips({DateTime? now}) async {
    recentReads++;
    return recent;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Auth extends Fake implements GoTrueClient {
  @override
  User get currentUser => const User(
    id: 'me',
    appMetadata: {},
    userMetadata: {},
    aud: '',
    createdAt: '',
  );
}

// Real query builders and HTTP serialization, in-memory Realtime transport.
class _Client extends SupabaseClient {
  _Client(http.Client httpClient)
    : super(
        'https://example.test',
        'unused',
        httpClient: httpClient,
        accessToken: () async => 'synthetic',
      );
  final feeds = <String, List<StreamController<List<Row>>>>{};
  final _auth = _Auth();
  @override
  GoTrueClient get auth => _auth;
  @override
  SupabaseQueryBuilder from(String table) {
    expectSync(table, 'trip_messages');
    return _Table(super.from(table), feeds);
  }
}

class _Table extends Fake implements SupabaseQueryBuilder {
  _Table(this.rest, this.feeds);
  final SupabaseQueryBuilder rest;
  final Map<String, List<StreamController<List<Row>>>> feeds;
  @override
  PostgrestFilterBuilder<PostgrestList> select([String columns = '*']) =>
      rest.select(columns);
  @override
  SupabaseStreamFilterBuilder stream({
    required List<String> primaryKey,
    bool private = false,
  }) {
    expectSync(primaryKey, ['id']);
    return _Feed(feeds);
  }
}

class _Feed extends Fake implements SupabaseStreamFilterBuilder {
  _Feed(this.feeds);
  final Map<String, List<StreamController<List<Row>>>> feeds;
  late String id;
  @override
  SupabaseStreamBuilder eq(String column, Object value) {
    expectSync(column, 'trip_id');
    id = value as String;
    return this;
  }

  @override
  SupabaseStreamBuilder order(String column, {bool ascending = false}) {
    expectSync(column, 'created_at');
    expectSync(ascending, isTrue);
    return this;
  }

  @override
  StreamSubscription<List<Row>> listen(
    void Function(List<Row>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final c = StreamController<List<Row>>();
    (feeds[id] ??= []).add(c);
    return c.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

void main() {
  late _Rides rides;
  late _Client client;
  late SupabaseChatRepository chat;
  late List<Uri> history;
  late List<String> avatars;
  late List<Row> stored;
  Completer<void>? gate;
  var offline = false;
  var signed = 0;
  var malformedAvatar = false;

  setUp(() {
    rides = _Rides();
    history = [];
    avatars = [];
    stored = [];
    gate = null;
    offline = false;
    signed = 0;
    malformedAvatar = false;
    client = _Client(
      MockClient((request) async {
        final url = request.url;
        Object? body;
        var status = 200;
        if (url.path.endsWith('/trip_messages')) {
          history.add(url);
          final filter = url.queryParameters['trip_id']!;
          expectSync(filter, startsWith('in.('));
          final ids = _tripIds(filter);
          final order = url.queryParameters['order']!;
          expectSync(order.split(',').first, startsWith('created_at.asc'));
          final offset = int.parse(url.queryParameters['offset'] ?? '0');
          final limit = int.parse(url.queryParameters['limit'] ?? '1000');
          final rows = stored.where((r) => ids.contains(r['trip_id'])).toList()
            ..sort(
              (a, b) => (a['created_at'] as String).compareTo(
                b['created_at'] as String,
              ),
            );
          body = rows.skip(offset).take(limit).toList();
          if (gate != null) await gate!.future;
          if (offline) {
            status = 400;
            body = {'code': 'offline', 'message': 'test failure'};
          }
        } else if (url.path.endsWith('/trip_counterpart_avatar_path')) {
          avatars.add(jsonDecode(request.body)['p_trip_id'] as String);
          if (avatars.last.startsWith('h')) {
            // Completed rides are not eligible for this avatar RPC.
            status = 403;
            body = {'code': 'closed', 'message': 'outside active trip'};
          } else {
            body = malformedAvatar ? ['unexpected'] : 'avatar.png';
          }
        } else if (url.path.contains('/object/sign/')) {
          expectSync(jsonDecode(request.body)['expiresIn'], 3600);
          body = {
            'signedURL':
                '/object/sign/profile-photos/avatar.png?revision=${++signed}',
          };
        } else {
          fail('Unexpected request: ${url.path}');
        }
        return http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    chat = SupabaseChatRepository(client, rides);
  });
  tearDown(() async {
    chat.dispose();
    await client.dispose();
  });

  testWidgets(
    '200 historical trips batch once; only assigned active trips get channels and avatars',
    (tester) async {
      rides.replace([
        for (var i = 0; i < 200; i++) trip('h$i'),
        trip('pending', 'driver_assigned'),
        {...trip('unassigned', 'accepted'), 'driver_id': null},
        trip('cancelled', 'cancelled'),
        {...trip('expired'), 'completed_at': '2000-01-01T00:00:00Z'},
      ]);

      expect(client.feeds, isEmpty);
      await tester.pump();
      expect(avatars, isEmpty);
      expect(history.length, inExclusiveRange(1, 200));
      final queried = history.expand((uri) {
        final filter = uri.queryParameters['trip_id']!;
        return _tripIds(filter);
      });
      expect(queried, unorderedEquals([for (var i = 0; i < 200; i++) 'h$i']));
      final count = history.length;
      rides.replace([...rides.trips, trip('live', 'accepted')]);
      rides.replace(rides.trips);
      await tester.pump();
      expect(client.feeds.keys, ['live']);
      expect(client.feeds['live'], hasLength(1));
      expect(avatars, ['live']);
      expect(history, hasLength(count));
      chat.clearSession();
    },
  );

  testWidgets(
    'completion keeps cache and final unread; offline retry restores ordering without duplicates',
    (tester) async {
      final first = message('first', 'live', 1);
      final own = message('own', 'live', 2, sender: 'me');
      final incoming = message('incoming', 'live', 3);
      final last = message('last', 'live', 4);
      rides.replace([trip('live', 'in_progress')]);
      final feed = client.feeds['live']!.single;
      feed.add([first]);
      await tester.pump();
      expect(chat.totalUnread, 0);
      feed.add([first, own, incoming]);
      await tester.pump();
      expect(chat.totalUnread, 1);
      stored.addAll([last, first, own, incoming]);
      offline = true;
      rides.replace([trip('live')]);
      await tester.pump();
      expect(feed.hasListener, isFalse);
      expect(chat.threads.single.messages.map((m) => m.id), [
        'first',
        'own',
        'incoming',
      ]);
      offline = false;
      rides.replace(rides.trips);
      await tester.pump();
      expect(chat.threads.single.messages.map((m) => m.id), [
        'first',
        'own',
        'incoming',
        'last',
      ]);
      expect(chat.totalUnread, 2);
      await chat.markRead('live');
      rides.replace(rides.trips);
      await tester.pump();
      expect(chat.totalUnread, 0);
      expect(history, hasLength(2));
      chat.clearSession();
    },
  );

  testWidgets(
    'startup history is not unread; late historical batch cannot overwrite a reactivated or removed trip',
    (tester) async {
      final a = message('old-a', 'a', 1);
      final b = message('old-b', 'b', 2);
      stored.addAll([a, b]);
      gate = Completer();
      rides.replace([trip('a'), trip('b')]);
      await tester.pump();
      rides.replace([trip('a', 'accepted')]);
      final feed = client.feeds['a']!.single;
      feed.add([a, message('active', 'a', 3)]);
      await tester.pump();
      gate!.complete();
      gate = null;
      await tester.pump();
      expect(chat.threadById('b'), isNull);
      expect(chat.threads.single.messages.map((m) => m.id), [
        'old-a',
        'active',
      ]);
      expect(chat.totalUnread, 0);
      rides.replace([trip('b')]);
      await tester.pump();
      expect(chat.threads.single.messages.map((m) => m.id), ['old-b']);
      expect(chat.totalUnread, 0);
      chat.clearSession();
    },
  );

  testWidgets(
    'clearing a session invalidates pending history even if the same trip id is seen again',
    (tester) async {
      stored.add(message('stale', 'a', 1));
      gate = Completer();
      final firstRequest = gate!;
      rides.replace([trip('a')]);
      await tester.pump();
      chat.clearSession();
      gate = null;
      stored.clear();
      stored.add(message('fresh', 'a', 2));
      rides.replace([trip('a')]);
      await tester.pump();
      firstRequest.complete();
      await tester.pump();
      expect(chat.threads.single.messages.map((m) => m.id), ['fresh']);
      expect(chat.totalUnread, 0);
      chat.clearSession();
    },
  );

  test(
    'long retained conversations include later pages in oldest-first order',
    () async {
      stored.addAll([for (var n = 0; n < 1005; n++) message('m$n', 'a', n)]);
      final ready = chat.watchThreads().firstWhere(
        (threads) =>
            threads.isNotEmpty &&
            threads.single.messages.length == stored.length,
      );
      rides.replace([trip('a')]);
      final result = (await ready.timeout(const Duration(seconds: 5))).single;
      expect(result.messages.map((m) => m.id), stored.map((r) => r['id']));
      expect(history.length, greaterThan(1));
      expect(result.unreadCount, 0);
    },
  );

  testWidgets(
    'active signed avatar refreshes before one hour, not after completion',
    (tester) async {
      rides.replace([trip('a', 'arrived')]);
      await tester.pump();
      final first = chat.threads.single.counterpartAvatarUrl;
      expect(first, isNotNull);
      await tester.pump(const Duration(minutes: 59));
      expect(chat.threads.single.counterpartAvatarUrl, isNot(first));
      expect(avatars, ['a', 'a']);
      rides.replace([trip('a')]);
      await tester.pump(const Duration(hours: 2));
      expect(avatars, ['a', 'a']);
      chat.clearSession();
    },
  );
  testWidgets(
    'closed active channel reopens, preserves ordering and counts only new counterpart messages',
    (tester) async {
      final one = message('one', 'a', 1);
      final two = message('two', 'a', 2);
      final three = message('three', 'a', 3);
      rides.replace([trip('a', 'accepted')]);
      final before = client.feeds['a']!.single;
      before.add([one]);
      await tester.pump();
      before.add([one, two]);
      await tester.pump();
      before.addError(StateError('airplane mode'));
      await before.close();
      await tester.pump();
      expect(chat.threads.single.messages.map((m) => m.id), ['one', 'two']);
      expect(chat.totalUnread, 1);
      await tester.pump(const Duration(seconds: 31));
      final after = client.feeds['a']!.last;
      expect(after, isNot(same(before)));
      after.add([one, two, three]);
      await tester.pump();
      expect(chat.threads.single.messages.map((m) => m.id), [
        'one',
        'two',
        'three',
      ]);
      expect(chat.totalUnread, 2);
      chat.clearSession();
    },
  );
  testWidgets(
    'a malformed cosmetic avatar response does not break message delivery',
    (tester) async {
      malformedAvatar = true;
      rides.replace([trip('a', 'accepted')]);
      client.feeds['a']!.single.add([message('first', 'a', 1)]);
      await tester.pump();
      expect(chat.threads.single.counterpartAvatarUrl, isNull);
      expect(chat.threads.single.messages.single.id, 'first');
      chat.clearSession();
    },
  );

  testWidgets(
    'a busy driver keeps 30 days of chats after the live list moves past them',
    (tester) async {
      final now = DateTime.now().toUtc();
      // 60 completed trips with 60 riders inside 30 days, newest first.
      final all = [
        for (var i = 0; i < 60; i++)
          {
            'id': 't$i',
            'status': 'completed',
            'rider_id': 'r$i',
            'driver_id': 'me',
            'requested_at': now
                .subtract(Duration(hours: 10 * i + 1))
                .toIso8601String(),
            'completed_at': now
                .subtract(Duration(hours: 10 * i))
                .toIso8601String(),
          },
      ];
      rides.recent = all;
      // The live list only holds the newest 50.
      rides.replace(all.take(50).toList());
      chat.dispose();
      chat = SupabaseChatRepository(client, rides);
      await tester.pump();
      expect(rides.recentReads, 2);
      expect(chat.threads, hasLength(60));
      final queried = history.expand(
        (uri) => _tripIds(uri.queryParameters['trip_id']!),
      );
      expect(queried, containsAll(['t50', 't59']));

      // A trip older than 30 days still drops out.
      rides.recent = [
        ...all,
        {
          ...all.last,
          'id': 'old',
          'rider_id': 'r-old',
          'completed_at': now
              .subtract(const Duration(days: 31))
              .toIso8601String(),
        },
      ];
      chat.dispose();
      chat = SupabaseChatRepository(client, rides);
      await tester.pump();
      expect(chat.threads, hasLength(60));
      rides.replace([]);
      rides.recent = [];
      chat.dispose();
      chat = SupabaseChatRepository(client, rides);
      await tester.pump();
    },
  );

  testWidgets('a live row replaces the 30-day read of the same trip', (
    tester,
  ) async {
    rides.recent = [trip('a', 'accepted')];
    chat.dispose();
    chat = SupabaseChatRepository(client, rides);
    await tester.pump();
    expect(client.feeds.keys, ['a']);
    await tester.pump();
    // The trip completes while the live list still holds it, then the live
    // list moves on. The chat must not come back as an open trip.
    rides.replace([trip('a')]);
    await tester.pump();
    rides.replace([]);
    await tester.pump();
    expect(chat.threads.single.id, isNotEmpty);
    expect(
      client.feeds['a']!.every((c) => c.isClosed || !c.hasListener),
      isTrue,
    );
    expect(chat.threads.single.isActiveTrip, isFalse);
    chat.clearSession();
  });
}
