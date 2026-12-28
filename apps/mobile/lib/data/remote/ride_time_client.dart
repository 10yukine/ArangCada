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
  RideTimeClient(this._inner, this._api, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final http.Client _inner;
  final Uri _api;
  final DateTime Function() _clock;

  /// Server time minus the phone's clock, from the last fresh response.
  /// Kept as an offset from the wall clock rather than a Stopwatch: on
  /// Android a Stopwatch stops while the phone sleeps, so a driver waking
  /// the screen would see an offer with more time left than the server.
  Duration? _offset;

  DateTime? now() => _offset == null ? null : _clock().toUtc().add(_offset!);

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
          _offset = sample.difference(_clock().toUtc());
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
