import 'package:flutter/foundation.dart';

import '../../demo/demo_data.dart';
import '../../core/geo/haversine.dart';
import '../../domain/fare/fare_matrix.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/demo_user.dart';
import '../../domain/state/driver_trip_state_machine.dart';

/// The single mutable state holder shared by every demo repository.
///
/// Separate repository interfaces remain replaceable, while their mock
/// implementations cannot drift into contradictory sessions or balances.
class DemoState extends ChangeNotifier {
  DemoState({DemoUser? initialUser, DateTime Function()? now})
    : _currentUser = initialUser,
      _now = now ?? DateTime.now;

  final DateTime Function() _now;

  DemoUser? get currentUser => _currentUser;

  DemoUser? _currentUser;

  DemoPlace pickup = DemoData.calambaCrossing;
  bool hasPickup = false;
  DemoPlace? destination;
  int passengerCount = 1;

  /// Which ride the commuter has selected on the ride-options sheet.
  RideType selectedRideType = RideType.special;
  UserFareClass userFareClass = UserFareClass.regular;
  DemoBooking? activeBooking;
  bool demoSafetyAlertRecorded = false;
  bool forceNoDriversAvailable = false;
  bool forceEtaFallback = false;
  int? tripRating;
  String? tripRatingComment;
  int? driverTripRating;
  String? driverTripRatingComment;
  String? liveTripId;
  String? liveDriverName;
  String? liveCommuterName;
  String? liveTodaName;
  // The signed-in driver's own TODA, for the driver home header. Read with the
  // profile; [liveTodaName] belongs to a trip and is empty between trips.
  String? driverTodaName;
  // The OTHER party's photo, from the caller's own point of view -- a
  // commuter reads their driver's, a driver reads their rider's. Populated
  // asynchronously via trip_counterpart_avatar_path() once the trip is
  // matched (see SupabaseRideRepository._applyTrip); null both before that
  // resolves and whenever there is honestly nothing to show (no photo
  // uploaded, or the trip has ended -- see that RPC's own scoping).
  String? liveCounterpartAvatarUrl;
  GeoCoordinate? liveDriverLocation;
  DateTime? liveDriverLocationReceivedAt;
  String? _liveDriverLocationUpdatedAt;
  String? _liveLocationDriverId;

  Duration? get liveDriverLocationAge => liveDriverLocationReceivedAt == null
      ? null
      : _now().difference(liveDriverLocationReceivedAt!);

  /// A restored ride can receive a snapshot that was already old. Only
  /// compare server timestamps with a synchronized clock, never phone time.
  Duration? driverLocationDisplayAge(DateTime? serverNow) {
    final elapsed = liveDriverLocationAge;
    if (liveDriverLocation == null || elapsed == null) return null;
    final updated = DateTime.tryParse(_liveDriverLocationUpdatedAt ?? '');
    if (updated == null) return null;
    final serverAge = serverNow?.difference(updated);
    // HTTP Date has whole-second precision and the measured response may
    // take a few seconds. A point materially ahead of that clock cannot be
    // certified fresh just because it arrived in this frame.
    if (serverAge != null && serverAge < const Duration(seconds: -5)) {
      return null;
    }
    final age = serverAge != null && serverAge > elapsed ? serverAge : elapsed;
    return age.isNegative ? null : age;
  }

  // After a cold start a driver may already have lost signal. Measure the
  // wait separately so the map never treats a missing point as a real fix.
  DateTime? _waitingForDriverSince;
  void waitForDriverLocation() {
    if (liveDriverLocationReceivedAt == null) _waitingForDriverSince ??= _now();
  }

  Duration? get driverLocationSilence {
    final since = liveDriverLocationReceivedAt ?? _waitingForDriverSince;
    return since == null ? null : _now().difference(since);
  }

  /// Server time identifies an update; local receipt time measures its age.
  /// Replaying the same row on reconnect must not make a frozen marker fresh.
  void recordLiveDriverLocation(
    GeoCoordinate coordinate, {
    required String driverId,
    required String? updatedAt,
  }) {
    if (_liveLocationDriverId == driverId &&
        _liveDriverLocationUpdatedAt != null) {
      final previous = DateTime.tryParse(_liveDriverLocationUpdatedAt!);
      final incoming = DateTime.tryParse(updatedAt ?? '');
      if (previous != null && incoming != null && !incoming.isAfter(previous)) {
        return;
      }
    }
    _waitingForDriverSince = null;
    liveDriverLocation = coordinate;
    if (_liveLocationDriverId != driverId ||
        _liveDriverLocationUpdatedAt != updatedAt ||
        liveDriverLocationReceivedAt == null) {
      _liveLocationDriverId = driverId;
      _liveDriverLocationUpdatedAt = updatedAt;
      liveDriverLocationReceivedAt = _now();
    }
  }

  void clearLiveDriverLocation() {
    _waitingForDriverSince = null;
    liveDriverLocation = null;
    liveDriverLocationReceivedAt = null;
    _liveDriverLocationUpdatedAt = null;
    _liveLocationDriverId = null;
  }

  DateTime? completionAvailableAt;

  /// The commuter's in-app consent that lifts the driver's 100 m rule:
  /// "My driver is here" at pickup, "Get off early" during the trip.
  bool riderConfirmedPickup = false;
  bool riderRequestedStop = false;
  bool driverGpsForegroundOnly = false;
  final DriverTripStateMachine driverTrip = DriverTripStateMachine();

  /// Sample content is OFF by default. Pre-populated chats read as things
  /// that actually happened, which is misleading on a first run. Demo Tools
  /// turns them on for a walkthrough.
  bool sampleContentEnabled = false;

  void setCurrentUser(DemoUser? user) {
    if (identical(_currentUser, user)) return;
    if (_currentUser?.email != user?.email) {
      pickup = DemoData.calambaCrossing;
      hasPickup = false;
    }
    _currentUser = user;
    notifyListeners();
  }

  /// Sets the booking origin. The fare engine reads [pickup], so a screen
  /// that merely *labels* a GPS fix without calling this would price the ride
  /// from a different point than the one shown to the commuter.
  void setPickup(DemoPlace place) {
    pickup = place;
    hasPickup = true;
    notifyListeners();
  }

  void setDestination(DemoPlace place) {
    destination = place;
    notifyListeners();
  }

  void setSelectedRideType(RideType value) {
    if (selectedRideType == value) return;
    selectedRideType = value;
    // Special seats at most 3, so a party of 4 cannot carry over silently.
    if (value == RideType.special && passengerCount > 3) passengerCount = 3;
    notifyListeners();
  }

  void setPassengerCount(int value) {
    if (passengerCount == value) return;
    passengerCount = value;
    notifyListeners();
  }

  void setDriverTodaName(String? value) {
    if (driverTodaName == value) return;
    driverTodaName = value;
    notifyListeners();
  }

  void setUserFareClass(UserFareClass value) {
    if (userFareClass == value) return;
    userFareClass = value;
    notifyListeners();
  }

  void setActiveBooking(DemoBooking booking) {
    activeBooking = booking;
    tripRating = null;
    tripRatingComment = null;
    notifyListeners();
  }

  void bookingChanged() => notifyListeners();

  void setSampleContent(bool enabled) {
    if (sampleContentEnabled == enabled) return;
    sampleContentEnabled = enabled;
    notifyListeners();
  }

  void setForceNoDriversAvailable(bool value) {
    forceNoDriversAvailable = value;
    notifyListeners();
  }

  void setForceEtaFallback(bool value) {
    forceEtaFallback = value;
    notifyListeners();
  }

  void submitTripRating(int stars, String? comment) {
    if (activeBooking?.status != BookingStatus.completed) {
      throw StateError('A completed trip is required before rating.');
    }
    if (tripRating != null) {
      throw StateError('This demo trip has already been rated.');
    }
    if (stars < 1 || stars > 5) throw ArgumentError.value(stars);
    tripRating = stars;
    final trimmed = comment?.trim();
    tripRatingComment = trimmed == null || trimmed.isEmpty ? null : trimmed;
    notifyListeners();
  }

  /// Mirrors [submitTripRating] for the driver rating the passenger. A
  /// separate field because the driver side has no [DemoBooking] -- it runs
  /// entirely on [DriverTripStateMachine].
  void submitDriverTripRating(int stars, String? comment) {
    if (driverTrip.status != DriverTripStatus.completed) {
      throw StateError('A completed trip is required before rating.');
    }
    if (driverTripRating != null) {
      throw StateError('This demo trip has already been rated.');
    }
    if (stars < 1 || stars > 5) throw ArgumentError.value(stars);
    driverTripRating = stars;
    final trimmed = comment?.trim();
    driverTripRatingComment = trimmed == null || trimmed.isEmpty
        ? null
        : trimmed;
    notifyListeners();
  }

  /// Rating is over; the driver returns to available and this trip's rating
  /// state clears so the next trip starts fresh.
  void finishDriverTrip() {
    driverTrip.finishTrip();
    driverTripRating = null;
    driverTripRatingComment = null;
    liveTripId = null;
    liveDriverName = null;
    liveCommuterName = null;
    liveTodaName = null;
    liveCounterpartAvatarUrl = null;
    clearLiveDriverLocation();
    completionAvailableAt = null;
    riderConfirmedPickup = false;
    riderRequestedStop = false;
    notifyListeners();
  }

  void recordSafetyAlert() {
    demoSafetyAlertRecorded = true;
    notifyListeners();
  }

  void driverChanged() => notifyListeners();

  void reset() {
    _currentUser = null;
    pickup = DemoData.calambaCrossing;
    hasPickup = false;
    destination = null;
    passengerCount = 1;
    userFareClass = UserFareClass.regular;
    activeBooking = null;
    demoSafetyAlertRecorded = false;
    forceNoDriversAvailable = false;
    forceEtaFallback = false;
    tripRating = null;
    tripRatingComment = null;
    driverTripRating = null;
    driverTripRatingComment = null;
    liveTripId = null;
    liveDriverName = null;
    liveCommuterName = null;
    liveTodaName = null;
    driverTodaName = null;
    liveCounterpartAvatarUrl = null;
    clearLiveDriverLocation();
    completionAvailableAt = null;
    riderConfirmedPickup = false;
    riderRequestedStop = false;
    sampleContentEnabled = false;
    driverGpsForegroundOnly = false;
    driverTrip.reset();
    notifyListeners();
  }
}
