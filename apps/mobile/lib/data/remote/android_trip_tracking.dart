import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keeps the existing authenticated publisher alive on Android. Only an
/// opaque generation number crosses the channel, never a trip ID or token.
class AndroidTripTracking extends ChangeNotifier with WidgetsBindingObserver {
  AndroidTripTracking() {
    WidgetsBinding.instance.addObserver(this);
    _channelOwner = this;
    _channel.setMethodCallHandler(_onServiceEvent);
  }

  static const _channel = MethodChannel('ph.calamba.arangcada/trip_location');
  static AndroidTripTracking? _channelOwner;
  static int _nextGeneration = 0;
  String? _trip;
  int? _generation;
  bool _running = false;
  bool _failed = false;
  bool _needsTripProof = false;
  bool _background =
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;

  bool get foregroundOnly => _trip != null && _failed;

  // A request queued on Android is not a foreground service. Wait until
  // startForeground has actually posted the notification before hidden fixes.
  bool get canSample => !_background || _running;

  bool get needsNativeCheck => _background;

  /// Recheck the native elapsed clock before reading or sending while hidden:
  /// Android may wake a Dart timer before delivering the stop event. A check
  /// is not an upload acknowledgement and never extends the lease.
  Future<bool> checkBackgroundAccess() async {
    if (!_background) return true;
    final generation = _generation;
    if (!_running || generation == null) return false;
    final ok = await _invoke('check', generation);
    if (_generation != generation) return false;
    if (!ok) rejected(_trip!);
    return ok && _running;
  }

  void sync(String? trip) {
    if (_trip == trip) return;
    _stop();
    _trip = trip;
    _failed = false;
    // A snapshot seen while hidden can be arbitrarily old by the next
    // visible launch. First validate that trip with a normal foreground write.
    _needsTripProof = trip != null && _background;
    if (trip != null && !_background) _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    _background = state != AppLifecycleState.resumed;
    if (!_background &&
        !_needsTripProof &&
        _trip != null &&
        _generation == null) {
      _start();
    }
    notifyListeners();
  }

  void _start() {
    final generation = _generation = ++_nextGeneration;
    unawaited(_send('start', generation));
  }

  // Supabase pauses Realtime when the activity disappears. Only a fresh
  // trip-scoped successful write can revalidate a rejected ride on resume.
  void accepted(String trip) {
    if (_trip != trip) return;
    if (_needsTripProof && !_background) {
      _needsTripProof = false;
      _start();
      return;
    }
    final generation = _generation;
    if (_running && generation != null) unawaited(_send('renew', generation));
  }

  void rejected(String trip) {
    if (_trip != trip) return;
    _needsTripProof = true;
    unavailable(trip);
  }

  /// OS permission/GPS failure is retryable on a visible resume.
  void unavailable(String trip) {
    if (_trip != trip) return;
    final changed = !_failed || _generation != null;
    _stop();
    _failed = true;
    if (changed) notifyListeners();
  }

  Future<bool> _invoke(String method, int generation) async {
    try {
      return await _channel.invokeMethod<bool>(method, generation) == true;
    } on PlatformException {
      // The OS can refuse foreground service startup or revoke access.
    } on MissingPluginException {
      // GPS still works with the screen open.
    }
    return false;
  }

  Future<void> _send(String method, int generation) async {
    final ok = await _invoke(method, generation);
    if (_generation != generation) return;
    if (!ok) {
      if (method == 'renew') {
        rejected(_trip!);
      } else {
        unavailable(_trip!);
      }
    } else if (method == 'start') {
      _running = true;
      _failed = false;
      notifyListeners();
    }
  }

  Future<void> _onServiceEvent(MethodCall call) async {
    if (call.method != 'stopped' ||
        _generation == null ||
        call.arguments != _generation) {
      return;
    }
    // The native grace period or OS policy ended the lease. A stale
    // foreground resume must not buy another 15 minutes without a good write.
    _needsTripProof = true;
    _generation = null;
    _running = false;
    _failed = true;
    notifyListeners();
  }

  void _stop() {
    final generation = _generation;
    _generation = null;
    _running = false;
    if (generation != null) unawaited(_send('stop', generation));
  }

  @override
  void dispose() {
    _stop();
    if (identical(_channelOwner, this)) {
      _channelOwner = null;
      _channel.setMethodCallHandler(null);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
