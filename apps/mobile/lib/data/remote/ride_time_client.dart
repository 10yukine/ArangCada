import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

final rideNowProvider = Provider<DateTime? Function()>(
  (ref) =>
      () => null,
);

/// Estimate ride deadlines from the API's existing responses. This only
/// affects ride timers. Authentication and the system clock are unchanged.
class RideTimeClient extends http.BaseClient {
  RideTimeClient(this._inner, this._api);

  final http.Client _inner;
  final Uri _api;
  DateTime? _serverTime;
  final _elapsed = Stopwatch();

  DateTime? now() => _serverTime?.add(_elapsed.elapsed);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url;
    if (uri.scheme != 'https' ||
        uri.origin != _api.origin ||
        !uri.path.startsWith('/rest/v1/')) {
      return _inner.send(request);
    }
    final latency = Stopwatch()..start();
    final response = await _inner.send(request);
    final date = response.headers['date'];
    if (date != null &&
        response.statusCode >= 200 &&
        response.statusCode < 300 &&
        (response.headers['age'] ?? '0') == '0' &&
        latency.elapsed < const Duration(seconds: 4)) {
      try {
        final sample = HttpDate.parse(date);
        // Date has whole-second precision. Ignore jitter between responses.
        final current = now();
        if (current == null ||
            sample.difference(current).abs() > const Duration(seconds: 1)) {
          _serverTime = sample;
          _elapsed
            ..reset()
            ..start();
        }
      } catch (_) {
        // A malformed optional header must never break a successful request.
      }
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
