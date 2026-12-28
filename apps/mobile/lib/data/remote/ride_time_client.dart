import 'dart:async';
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
    final response =
        request is http.Request &&
            request is! http.Abortable &&
            _isLiveUpdate(request)
        ? await _sendLiveUpdate(request)
        : await _inner.send(request);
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

  // Only the small full-row feeds and location calls. The SDK builds
  // stream snapshots with select(*). History has an explicit projection.
  static bool _isLiveUpdate(http.Request request) {
    final uri = request.url;
    return switch (request.method) {
      'GET' =>
        uri.queryParameters['select'] == '*' &&
            (uri.path == '/rest/v1/trips' ||
                uri.path == '/rest/v1/driver_availability'),
      'POST' => const {
        '/rest/v1/rpc/publish_driver_location',
        '/rest/v1/rpc/set_driver_availability',
        '/rest/v1/rpc/rider_reached_destination',
      }.contains(uri.path),
      _ => false,
    };
  }

  // A stalled write holds the single GPS publishing slot. Abort the actual
  // request and wait for the transport to finish before releasing that slot.
  // The next tick samples a new fix. Never retry the old coordinate here.
  Future<http.StreamedResponse> _sendLiveUpdate(http.Request request) async {
    final abort = Completer<void>();
    final bounded =
        http.AbortableRequest(
            request.method,
            request.url,
            abortTrigger: abort.future,
          )
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..persistentConnection = request.persistentConnection
          ..headers.addAll(request.headers)
          ..bodyBytes = await request.finalize().toBytes();
    final timer = Timer(const Duration(seconds: 15), abort.complete);
    try {
      final response = await _inner.send(bounded);
      // Signal can drop after the headers arrive, too.
      final bytes = await response.stream.toBytes();
      return http.StreamedResponse(
        http.ByteStream.fromBytes(bytes),
        response.statusCode,
        request: request,
        headers: response.headers,
        contentLength: response.contentLength,
        isRedirect: response.isRedirect,
        persistentConnection: response.persistentConnection,
        reasonPhrase: response.reasonPhrase,
      );
    } finally {
      timer.cancel();
    }
  }

  @override
  void close() => _inner.close();
}
