import 'dart:convert';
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

  for (final beforeHeaders in [true, false]) {
    testWidgets(
      'stalled GPS upload aborts and the next fix can send (headers pending: $beforeHeaders)',
      (tester) async {
        final fixes = <String>[];
        final contentTypes = <String?>[];
        final gps = api.resolve('/rest/v1/rpc/publish_driver_location');
        final transport = MockClient.streaming((request, body) async {
          fixes.add(await body.bytesToString());
          contentTypes.add(request.headers['content-type']);
          if (fixes.length > 1) {
            return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
          }
          if (request case http.Abortable(:final abortTrigger?)) {
            if (beforeHeaders) {
              await abortTrigger;
              throw http.RequestAbortedException(request.url);
            }
            Stream<List<int>> stalledBody() async* {
              yield utf8.encode('{');
              await abortTrigger;
              throw http.RequestAbortedException(request.url);
            }

            return http.StreamedResponse(stalledBody(), 200);
          }
          throw StateError('No way to cancel the held GPS upload');
        });
        final client = RideTimeClient(staleClockRetryClient(transport), api);
        addTearDown(client.close);
        Future<http.Response> publish(int value) => client.post(
          gps,
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'p_lat': value}),
        );
        final pending = expectLater(
          publish(1),
          throwsA(isA<http.RequestAbortedException>()),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 15));
        await pending;
        expect((await publish(2)).body, '{}');
        expect(contentTypes, ['application/json', 'application/json']);
        expect(fixes, ['{"p_lat":1}', '{"p_lat":2}']);
      },
    );
  }

  test('only live snapshots and GPS writes receive a deadline', () async {
    final transport = MockClient.streaming((request, body) async {
      await body.drain<void>();
      final cancellable =
          request is http.Abortable && request.abortTrigger != null;
      return http.StreamedResponse(
        Stream.value(utf8.encode('$cancellable')),
        200,
      );
    });
    final client = RideTimeClient(staleClockRetryClient(transport), api);
    addTearDown(client.close);
    for (final path in ['trips', 'driver_availability']) {
      final response = await client.get(api.resolve('/rest/v1/$path?select=*'));
      expect(response.body, 'true');
    }
    for (final name in [
      'set_driver_availability',
      'publish_driver_location',
      'rider_reached_destination',
    ]) {
      final uri = api.resolve('/rest/v1/rpc/$name');
      expect((await client.post(uri)).body, 'true');
      expect(
        (await client.post(uri.replace(host: 'other.test'))).body,
        'false',
      );
    }
    for (final name in ['request_ride', 'complete_trip', 'create_sos_report']) {
      final response = await client.post(api.resolve('/rest/v1/rpc/$name'));
      expect(response.body, 'false');
    }
    expect(
      (await client.get(api.resolve('/rest/v1/trips?select=id'))).body,
      'false',
    );
  });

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
