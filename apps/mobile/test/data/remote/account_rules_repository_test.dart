import 'dart:convert';

import 'package:arangcada/data/repositories/account_rules_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late SupabaseAccountRulesRepository repository;
  late List<http.Request> requests;
  var removed = true;
  setUp(() {
    requests = [];
    removed = true;
    final transport = MockClient((request) async {
      requests.add(request);
      final body = switch ((request.method, request.url.path)) {
        ('POST', '/rest/v1/rpc/reports_about_me') => [
          {
            'id': 'r1',
            'trip_at': '2026-12-25T09:00:00Z',
            'category': 'unpaid_fare',
            'status': 'open',
            'paused_until': null,
            'my_statement': null,
          },
        ],
        ('POST', '/rest/v1/rpc/answer_report') => null,
        ('POST', '/rest/v1/rpc/average_rating') => [
          {'average': 4.75, 'total': 12},
        ],
        ('GET', '/rest/v1/personal_blocks') => [
          {'blocked_id': 'p1', 'blocked_name': 'Sample'},
        ],
        ('DELETE', '/rest/v1/personal_blocks') => [
          if (removed) {'blocked_id': 'p1'},
        ],
        _ => throw StateError('Unexpected request ${request.url.path}'),
      };
      return http.Response(
        body == null ? '' : jsonEncode(body),
        body == null ? 204 : 200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    });
    final client = SupabaseClient(
      'https://example.test',
      'test-key',
      httpClient: transport,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(transport.close);
    addTearDown(client.dispose);
    repository = SupabaseAccountRulesRepository(client);
  });

  test(
    'loads my reports and sends the response against the right report',
    () async {
      final report = (await repository.reportsAboutMe()).single;
      expect(report.category, 'unpaid_fare');
      expect(report.closed, isFalse);
      await repository.answer(report.id, 'My reply');
      expect(jsonDecode(requests.last.body), {
        'p_complaint_id': 'r1',
        'p_statement': 'My reply',
      });
    },
  );

  test('unblock targets and confirms just the selected person', () async {
    final person = (await repository.blockedPeople()).single;
    expect(person.name, 'Sample');
    await repository.unblock(person.id);
    expect(requests.last.url.queryParameters['blocked_id'], 'eq.p1');
    expect(requests.last.url.queryParameters['select'], 'blocked_id');
    removed = false;
    await expectLater(repository.unblock(person.id), throwsStateError);
  });

  test('own rating and active trip rating use different scopes', () async {
    for (final id in [null, 'trip-1']) {
      expect(await repository.averageRating(id), (average: 4.75, total: 12));
      expect(jsonDecode(requests.last.body), {'p_trip_id': id});
    }
  });
}
