import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keeps the existing authenticated publisher alive on Android. Only an
/// opaque generation number crosses the channel, never a trip ID or token.
class AndroidTripTracking extends ChangeNotifier with WidgetsBindingObserver {
  AndroidTripTracking() {
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler(_onServiceEvent);
  }

  static const _channel = MethodChannel('ph.calamba.arangcada/trip_location');
  static int _nextGeneration = 0;
  String? _trip;
  int? _generation;
  bool _failed = false;
  bool _background = switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.paused ||
    AppLifecycleState.detached ||
    AppLifecycleState.hidden => true,
    _ => false,
  };

  bool get foregroundOnly => _trip != null && _failed;
  bool get canSample => !_background || _generation != null;

  void sync(String? trip) {
    if (_trip == trip) return;
    _stop();
    _trip = trip;
    _failed = false;
    if (trip != null && !_background) _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    _background = state != AppLifecycleState.resumed;
    if (!_background && _trip != null && _generation == null) _start();
    notifyListeners();
  }

  void _start() {
    final generation = _generation = ++_nextGeneration;
    unawaited(_send('start', generation));
  }

  // Supabase pauses Realtime when the activity disappears. A successful
  // trip-scoped write is also proof that the server still accepts this ride.
  void accepted(String trip) {
    final generation = _generation;
    if (_trip == trip && generation != null) {
      unawaited(_send('renew', generation));
    }
  }

  void rejected(String trip) {
    if (_trip != trip || _generation == null) return;
    _stop();
    _failed = true;
    notifyListeners();
  }

  Future<void> _send(String method, int generation) async {
    var ok = false;
    try {
      ok = await _channel.invokeMethod<bool>(method, generation) == true;
    } on PlatformException {
      // The OS can refuse foreground service startup or revoke access.
    } on MissingPluginException {
      // GPS still works with the screen open.
    }
    if (_generation != generation) return;
    if (!ok) {
      _stop();
      _failed = true;
      notifyListeners();
    } else if (_failed) {
      _failed = false;
      notifyListeners();
    }
  }

  Future<void> _onServiceEvent(MethodCall call) async {
    if (call.method != 'stopped' ||
        _generation == null ||
        call.arguments != _generation)
      return;
    _generation = null;
    _failed = true;
    notifyListeners();
  }

  void _stop() {
    final generation = _generation;
    _generation = null;
    if (generation != null) unawaited(_send('stop', generation));
  }

  @override
  void dispose() {
    _stop();
    _channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
