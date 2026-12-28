import 'dart:io';

import 'package:arangcada/data/remote/ride_time_client.dart';
import 'package:arangcada/data/remote/stale_clock_retry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final api = Uri.parse('https://example.test');
  final endpoint = api.resolve('/rest/v1/trips');
  final server = DateTime.utc(2026, 6, 1);

  test('ride clock follows the successful API response after retry', () async {
    var calls = 0;
    final client = RideTimeClient(
      staleClockRetryClient(
        MockClient((request) async {
          calls++;
          return http.Response(
            '[]',
            calls == 1 ? 401 : 200,
            request: request,
            headers: {'date': HttpDate.format(server)},
          );
        }),
      ),
      api,
    );
    addTearDown(client.close);
    final response = await client.get(endpoint);
    expect(response.body, '[]');
    expect(calls, 2);
    expect(
      client.now()!.difference(server).abs(),
      lessThan(const Duration(seconds: 2)),
    );
  });

  test(
    'only a fresh successful response from the data API sets ride time',
    () async {
      var headers = <String, String>{'date': HttpDate.format(server)};
      var status = 200;
      final client = RideTimeClient(
        MockClient(
          (request) async =>
              http.Response('ok', status, request: request, headers: headers),
        ),
        api,
      );
      addTearDown(client.close);
      await client.get(endpoint.replace(scheme: 'http'));
      await client.get(endpoint.replace(host: 'other.test'));
      await client.get(api.resolve('/storage/v1/object/sample'));
      status = 500;
      await client.get(endpoint);
      status = 200;
      headers['age'] = '86';
      await client.get(endpoint);
      headers = {'date': 'bad date'};
      expect((await client.get(endpoint)).body, 'ok');
      expect(client.now(), isNull);
      headers = {'date': HttpDate.format(server)};
      await client.get(endpoint);
      headers = {};
      await client.get(endpoint);
      expect(
        client.now()!.difference(server).abs(),
        lessThan(const Duration(seconds: 2)),
      );
    },
  );

  // A Stopwatch does not run while an Android phone sleeps, so a server time
  // kept that way fell behind by the length of the sleep.
  test(
    'ride time keeps up across a phone sleep with no new response',
    () async {
      var wall = DateTime.utc(2026, 6, 1, 0, 0, 30); // phone 30 s fast
      final client = RideTimeClient(
        MockClient(
          (request) async => http.Response(
            '[]',
            200,
            request: request,
            headers: {'date': HttpDate.format(server)},
          ),
        ),
        api,
        clock: () => wall,
      );
      addTearDown(client.close);
      await client.get(endpoint);
      expect(client.now(), server);
      wall = wall.add(const Duration(minutes: 10));
      expect(client.now(), server.add(const Duration(minutes: 10)));
    },
  );
}
