import 'dart:convert';

import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _lgu = AdminSession(
  name: 'Fixture',
  userId: 'admin',
  role: AdminRole.lgu,
  connected: true,
);

void main() {
  // Klaud's local retest (Dec 27): one read in the dashboard's first load got
  // no HTTP response at all (net::ERR_EMPTY_RESPONSE), and the whole dashboard
  // showed its red banner until Retry. Table reads are GETs, which postgrest
  // already sends again after a network error. The dashboard's functions went
  // as POSTs, which it never sends again, so one dropped function call failed
  // the load. They only read (all STABLE), so they now go as GETs too.
  test(
    'a dropped connection on any dashboard read is sent again, and the load succeeds',
    () async {
      final dropped = <String>{};
      final methods = <String, String>{};
      final client = SupabaseClient(
        'http://127.0.0.1:1',
        'local-placeholder',
        httpClient: MockClient((request) async {
          final endpoint = request.url.pathSegments.last;
          methods[endpoint] = request.method;
          // Every endpoint loses its first request, the way the relay dropped
          // toda_zones and archived_records_json.
          if (dropped.add(endpoint)) {
            throw http.ClientException('Connection closed', request.url);
          }
          return http.Response(
            jsonEncode(<Object>[]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);

      final snapshot = await SupabaseAdminRepository(client).load(_lgu);

      expect(snapshot.drivers, isEmpty);
      for (final fn in const [
        'admin_list_drivers',
        'archived_records_json',
        'account_flags',
        'driver_average_ratings',
      ]) {
        expect(methods[fn], 'GET', reason: '$fn should be sent as a read');
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
