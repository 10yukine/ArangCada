import 'dart:convert';

import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/mock/mock_fare_repository.dart';
import 'package:arangcada/data/remote/supabase_ride_repository.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _NoGps implements LocationRepository {
  @override
  Future<bool> hasPermission() async => false;
  @override
  Future<LocationFix> currentLocation() => throw StateError('no GPS');
}

void main() {
  late SupabaseClient client;
  late DemoState state;
  late SupabaseRideRepository rides;
  late List<http.Request> requests;
  late List<http.Request> startup;
  Object? tripsAnswer;

  setUp(() async {
    requests = [];
    tripsAnswer = [];
    client = SupabaseClient(
      'https://example.test',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      realtimeClientOptions: RealtimeClientOptions(
        transport: (_, _) => throw StateError('no realtime in tests'),
      ),
      httpClient: MockClient((request) async {
        Object? data = [];
        if (request.url.path.endsWith('/token')) {
          data = {
            'access_token': 'test-token',
            'refresh_token': 'test-refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': 'rider',
              'email': 'rider@example.test',
              'aud': 'authenticated',
              'role': 'authenticated',
              'app_metadata': {},
              'user_metadata': {},
              'created_at': '2026-09-01T00:00:00Z',
            },
          };
        } else {
          requests.add(request);
          if (request.url.path.endsWith('/rpc/driver_earnings_summary')) {
            data = [
              {
                'today_centavos': 12000,
                'today_trips': 3,
                'total_centavos': 1234500,
                'total_trips': 600,
              },
            ];
          } else if (request.url.path.endsWith('/rest/v1/trips') &&
              request.url.queryParameters.containsKey('select') &&
              !request.url.queryParameters['select']!.contains('*')) {
            data = tripsAnswer;
          }
        }
        return http.Response(
          jsonEncode(data),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    await client.auth.signInWithPassword(
      email: 'rider@example.test',
      password: 'test',
    );
    state = DemoState(
      initialUser: const DemoUser(
        email: 'rider@example.test',
        displayName: 'Commuter',
        role: DemoRole.commuter,
      ),
    );
    rides = SupabaseRideRepository(
      client,
      state,
      _NoGps(),
      const MockFareRepository(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    startup = List.of(requests);
    requests.clear();
  });
  tearDown(() async {
    rides.dispose();
    state.dispose();
    await client.dispose();
  });

  test('earnings ask for the phone\'s own local day', () async {
    final now = DateTime(2026, 12, 27, 23, 30);
    final earnings = await rides.loadEarningsSummary(now: now);
    final request = requests.single;
    expect(request.url.path, endsWith('/rpc/driver_earnings_summary'));
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    expect(
      DateTime.parse(body['p_day_start'] as String),
      DateTime(2026, 12, 27).toUtc(),
    );
    expect(
      DateTime.parse(body['p_day_end'] as String),
      DateTime(2026, 12, 28).toUtc(),
    );
    expect(earnings.totalTrips, 600);
    expect(earnings.totalCentavos, 1234500);
    expect(rides.lastEarnings, same(earnings));
  });

  test('a receipt for an older trip is read by id, own trips only', () async {
    tripsAnswer = {'id': 'old', 'status': 'completed', 'final_fare': 50};
    final trip = await rides.tripById('old');
    expect(trip?['final_fare'], 50);
    final query = requests.single.url.queryParameters;
    expect(query['id'], 'eq.old');
    expect(query['rider_id'], 'eq.rider');
    expect(query['select'], isNot(contains('*')));
    expect(query['select'], contains('receipt_ref'));
  });

  test('a receipt for a trip already in the list asks nothing', () async {
    rides.receiveTripsForTest([
      {'id': 'fresh', 'status': 'completed', 'final_fare': 40},
    ]);
    final trip = await rides.tripById('fresh');
    expect(trip?['final_fare'], 40);
    expect(requests, isEmpty);
  });

  test('history pages are newest first, 30 at a time', () async {
    tripsAnswer = [
      {'id': 'p1', 'status': 'completed'},
    ];
    final page = await rides.loadTripHistoryPage(30);
    expect(page.single['id'], 'p1');
    final request = requests.single;
    final query = request.url.queryParameters;
    expect(query['rider_id'], 'eq.rider');
    expect(query['order'], 'requested_at.desc.nullslast,id.desc.nullslast');
    expect(query['offset'], '30');
    expect(query['limit'], '30');
  });

  test(
    'the chat list reads open trips and 30 days of completed ones',
    () async {
      tripsAnswer = [
        {'id': 'c1', 'status': 'completed'},
      ];
      final rows = await rides.loadRecentTrips(now: DateTime.utc(2026, 12, 27));
      expect(rows.single['id'], 'c1');
      final query = requests.single.url.queryParameters;
      expect(query['rider_id'], 'eq.rider');
      expect(
        query['or'],
        contains('completed_at.gte.2026-11-27T00:00:00.000Z'),
      );
      expect(query['or'], contains('status.in.(accepted,'));
      expect(query['select'], contains('rider_display_name'));
      expect(query['limit'], '1000');
    },
  );

  test('the live list asks for the newest 50 trips by last change', () {
    final query = startup
        .where((r) => r.url.path.endsWith('/rest/v1/trips'))
        .single
        .url
        .queryParameters;
    expect(query['rider_id'], 'eq.rider');
    expect(query['order'], startsWith('updated_at.desc'));
    expect(query['limit'], '${SupabaseRideRepository.tripStreamLimit}');
    expect(SupabaseRideRepository.tripStreamLimit, 50);
  });

  test('rows arrive newest change first and are kept newest request first', () {
    rides.receiveTripsForTest([
      {
        'id': 'b',
        'status': 'completed',
        'requested_at': '2026-12-27T01:00:00Z',
      },
      {
        'id': 'c',
        'status': 'completed',
        'requested_at': '2026-12-27T02:00:00Z',
      },
      {
        'id': 'a',
        'status': 'completed',
        'requested_at': '2026-12-27T00:00:00Z',
      },
    ]);
    expect(rides.trips.map((t) => t['id']), ['c', 'b', 'a']);
  });
}
