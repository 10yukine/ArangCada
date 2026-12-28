import 'dart:async';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/geo/haversine.dart';
import '../../demo/demo_data.dart';
import '../../domain/fare/fare_calculator.dart';
import '../../domain/fare/fare_matrix.dart';
import '../../core/network/api_exceptions.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/demo_user.dart';
import '../../domain/models/ended_trip.dart';
import '../../domain/state/driver_trip_state_machine.dart';
import '../mock/demo_state.dart';
import '../repositories/fare_repository.dart';
import '../repositories/geocoding_repository.dart';
import '../repositories/location_repository.dart';
import 'android_trip_tracking.dart';

/// Mirrors server-authoritative ride rows into the existing mobile screens.
///
/// Critical writes always call a guarded SQL RPC; the client never patches a
/// trip, an approval or a fare directly.
class SupabaseRideRepository extends ChangeNotifier {
  SupabaseRideRepository(
    this._client,
    this._state,
    this._location,
    this._fares, {
    this._geocoding,
    this._rideNow,
    this._tracking,
  }) : _gpsOwner = _client.auth.currentUser?.id {
    _subscribeToTrips();
    if (_isDriver) {
      _state.addListener(_syncDriverPublisher);
      _tracking?.addListener(_trackingChanged);
      if (_tracking != null) {
        _authChanges = _client.auth.onAuthStateChange.listen(
          (_) {
            if (!_ownsDriverSession) _syncDriverPublisher();
          },
          onError: (Object _) {
            if (!_ownsDriverSession) _syncDriverPublisher();
          },
        );
      }
      _subscribeToAvailability(_userId);
    }
  }

  static const completionWindow = Duration(seconds: 60);

  /// How close the driver's GPS must be to mark arrival at the pickup point
  /// or complete at the drop-off point (the server enforces the same).
  static const tripStepRadiusMeters = 100.0;

  static bool sharesLiveDetails(String? status) => switch (status) {
    'accepted' ||
    'driver_en_route' ||
    'arrived' ||
    'in_progress' ||
    'emergency_reported' => true,
    _ => false,
  };

  /// Shown when a trip is closed but [finishDriverTrip] could not put the
  /// driver back online (no GPS fix, no connection, approval withdrawn).
  static const driverOfflineNotice =
      'You are offline. Switch Online to receive requests.';
  static const _uuid = Uuid();

  final AndroidTripTracking? _tracking;
  StreamSubscription<AuthState>? _authChanges;
  final SupabaseClient _client;
  final DemoState _state;
  final LocationRepository _location;
  final FareRepository _fares;
  final GeocodingRepository? _geocoding;
  final Map<DemoBooking, String> _bookingKeys = {};
  // Which trip's counterpart avatar is currently in flight or resolved, so
  // _applyTrip (called on every realtime row update, not just once per
  // trip) does not re-fire the RPC + signed-URL round trip on every single
  // GPS ping. Cleared whenever the live trip id itself changes.
  String? _counterpartAvatarTripId;

  late final _RideFeed _tripSubscription;
  _RideFeed? _locationSubscription;
  Timer? _locationTicker;
  Future<void>? _publishInFlight;
  int? _publishingSession;
  Future<LocationFix?>? _sampleInFlight;
  Future<LocationFix>? _driverFixInFlight;
  int _locationSession = 0;
  String? _publisherTrip;
  final String? _gpsOwner;
  ({LocationFix? fix, LocationFailure? error})? _publishedGps;

  /// In-memory only, scoped to this driver's current publishing session.
  ({LocationFix? fix, LocationFailure? error})? get publishedGps =>
      _canPublish ? _publishedGps : null;

  /// The offline dashboard and the go-online permission/fix check may overlap.
  /// Join only a pending read, never reuse a completed fix for a new request.
  Future<LocationFix> readDriverFix({bool automatic = false}) {
    final session = _locationSession;
    return _driverFixInFlight ??=
        (automatic ? _location.automaticFix() : _location.currentLocation())
            .whenComplete(() {
              if (session == _locationSession) _driverFixInFlight = null;
            });
  }

  bool _checkingRiderArrival = false;
  String? _riderArrivalReportedTripId;
  DateTime? _lastHeartbeatOk;
  bool _heartbeatStale = false;
  bool _disposed = false;
  List<Map<String, dynamic>> _trips = const [];
  Map<String, dynamic>? _activeTrip;

  bool get _isDriver => _state.currentUser?.role == DemoRole.driver;
  String get _userId => _client.auth.currentUser!.id;
  String? get connectionError =>
      _tripSubscription.failed || (_locationSubscription?.failed ?? false)
      ? 'Live trip updates are temporarily unavailable.'
      : null;
  Map<String, dynamic>? get activeTrip => _activeTrip;
  List<Map<String, dynamic>> get trips => List.unmodifiable(_trips);

  /// The driver reads Online, but the server has not taken a heartbeat for a
  /// minute. Dispatch skips a driver it has not heard from (see
  /// dispatch_settings.driver_fresh_seconds), so Driver Home says so instead
  /// of "Ready for requests".
  bool get heartbeatStale => _heartbeatStale;

  static BookingStatus commuterStatusFor(
    String status, {
    BookingStatus? previous,
  }) => switch (status) {
    'requested' ||
    'searching_driver' ||
    'driver_assigned' => BookingStatus.searching,
    'accepted' || 'driver_en_route' =>
      previous == BookingStatus.approaching
          ? BookingStatus.approaching
          : BookingStatus.matched,
    'arrived' => BookingStatus.approaching,
    'in_progress' || 'emergency_reported' => BookingStatus.inProgress,
    'completed' => BookingStatus.completed,
    'cancelled_by_rider' ||
    'cancelled_by_driver' ||
    'no_driver_available' => BookingStatus.cancelled,
    _ => throw ArgumentError.value(status, 'status', 'Unknown trip status'),
  };

  static DriverTripStatus? driverStatusFor(String status) => switch (status) {
    'driver_assigned' => DriverTripStatus.incoming,
    'accepted' || 'driver_en_route' => DriverTripStatus.accepted,
    'arrived' => DriverTripStatus.arrivedAtPickup,
    'in_progress' || 'emergency_reported' => DriverTripStatus.inProgress,
    'completed' => DriverTripStatus.completed,
    'cancelled_by_driver' => DriverTripStatus.declined,
    'cancelled_by_rider' || 'no_driver_available' => DriverTripStatus.available,
    'requested' || 'searching_driver' => null,
    _ => throw ArgumentError.value(status, 'status', 'Unknown trip status'),
  };

  static int completionSecondsRemaining(DateTime deadline, {DateTime? now}) {
    final remaining = deadline.difference(now ?? DateTime.now().toUtc());
    // Zero triggers automatic arrival confirmation. A fractional second
    // still left on the server must not be treated as elapsed.
    return (remaining.inMicroseconds / Duration.microsecondsPerSecond)
        .ceil()
        .clamp(0, completionWindow.inSeconds);
  }

  /// How many trips the live list holds. Older ones are read in pages
  /// ([loadTripHistoryPage]) or, for chats, by [loadRecentTrips].
  static const tripStreamLimit = 50;

  void _subscribeToTrips() {
    final ownerColumn = _isDriver ? 'driver_id' : 'rider_id';
    // Newest by updated_at, not requested_at: every change to a live trip
    // (an offer, acceptance, each step) sets updated_at, and nothing touches a
    // closed trip's updated_at again, so the live trip is always among the
    // newest rows even when its request is older than 50 others
    // (supabase/tests/117_late_offer_stays_in_capped_list_test.sql). The SDK
    // sorts every realtime change by this column and keeps the first 50.
    _tripSubscription = _RideFeed(
      current: _sessionActive,
      open: () => _client
          .from('trips')
          .stream(primaryKey: ['id'])
          .eq(ownerColumn, _userId)
          .order('updated_at', ascending: false)
          .limit(tripStreamLimit),
      receive: _receiveTrips,
      changed: notifyListeners,
    );
  }

  static int _newestRequestFirst(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) => (b['requested_at'] as String? ?? '').compareTo(
    a['requested_at'] as String? ?? '',
  );

  /// Whether the first trips snapshot has arrived, so an active ride (or
  /// none) is known. The router waits for it before a required update.
  bool get tripsKnown => _tripsKnown;
  bool _tripsKnown = false;

  /// When this phone first saw each offer, by its own clock, so the
  /// countdown does not depend on the phone's clock agreeing with the server.
  DateTime? offerSeenAt(String tripId) => _offerSeenAt[tripId];
  final _offerSeenAt = <String, DateTime>{};

  // RPC replies and reconnect snapshots can arrive after a newer realtime
  // update. Compare only server versions of the same trip, never phone time.
  static bool _olderTrip(
    Map<String, dynamic> row,
    Map<String, dynamic>? known,
  ) {
    if (known == null || identical(row, known)) return false;
    final previous = DateTime.tryParse(known['updated_at'] as String? ?? '');
    if (previous == null) return false;
    final next = DateTime.tryParse(row['updated_at'] as String? ?? '');
    return next != null && next.isBefore(previous);
  }

  void _receiveTrips(List<Map<String, dynamic>> incoming) {
    if (_disposed) return;
    _tripsKnown = true;
    final now = DateTime.now();
    final previous = {
      for (final trip in _trips) trip['id']: trip,
      _activeTrip?['id']: ?_activeTrip,
    };
    final rows = <Map<String, dynamic>>[];
    for (final update in incoming) {
      final known = previous[update['id']];
      final row = _olderTrip(update, known) ? known! : update;
      rows.add(row);
      final id = row['id'] as String?;
      if (id == null) continue;
      if (row['status'] == 'driver_assigned') {
        _offerSeenAt.putIfAbsent(id, () => now);
      } else {
        _offerSeenAt.remove(id);
      }
    }
    // Screens read the list newest request first, as before.
    rows.sort(_newestRequestFirst);
    _trips = List.unmodifiable(rows);
    Map<String, dynamic>? selected;
    for (final trip in rows) {
      final status = trip['status'] as String?;
      if (status != null &&
          status != 'completed' &&
          status != 'cancelled_by_rider' &&
          status != 'cancelled_by_driver' &&
          status != 'no_driver_available') {
        selected = trip;
        break;
      }
    }
    if (selected == null && rows.isNotEmpty) {
      // The trip this phone is following, wherever its request sorts: an
      // offer for an older request can close after newer ones.
      final latest =
          rows.where((row) => row['id'] == _state.liveTripId).firstOrNull ??
          rows.first;
      // A closed trip is applied once, when it closes. The stream sends every
      // row again after a reconnect, and applying the same closed trip again
      // would put its pickup, destination and "completed" status onto whatever
      // the rider is booking next.
      final alreadyApplied =
          _activeTrip?['id'] == latest['id'] &&
          _activeTrip?['status'] == latest['status'];
      if (!alreadyApplied && latest['id'] == _state.liveTripId) {
        selected = latest;
      }
    }
    if (selected != null) {
      _applyTrip(selected);
      return;
    }
    notifyListeners();
  }

  bool _applyTrip(Map<String, dynamic> trip) {
    if (!_sessionActive()) return false;
    final tripId = trip['id'] as String;
    final existingIndex = _trips.indexWhere((row) => row['id'] == tripId);
    final known = _activeTrip?['id'] == tripId
        ? _activeTrip
        : existingIndex < 0
        ? null
        : _trips[existingIndex];
    if (_olderTrip(trip, known)) return false;
    final sameTrip = _state.liveTripId == tripId;
    if (existingIndex < 0) {
      _trips = [Map.unmodifiable(trip), ..._trips];
    } else {
      _trips = [..._trips]..[existingIndex] = Map.unmodifiable(trip);
    }
    final status = trip['status'] as String;
    final matched = sharesLiveDetails(status);
    final wasMatched = sharesLiveDetails(_activeTrip?['status'] as String?);
    final sameMatch =
        wasMatched &&
        _activeTrip?['id'] == tripId &&
        _activeTrip?['driver_id'] == trip['driver_id'];
    // The photo is also shown on the driver's offer card, before Accept.
    // trip_counterpart_avatar_path already allows driver_assigned.
    final showsPhoto = matched || status == 'driver_assigned';
    final previousStatus = _activeTrip?['status'] as String?;
    final showedPhoto = wasMatched || previousStatus == 'driver_assigned';
    final samePhoto =
        showedPhoto &&
        _activeTrip?['id'] == tripId &&
        _activeTrip?['driver_id'] == trip['driver_id'];
    _activeTrip = Map.unmodifiable(trip);
    _state.liveTripId = trip['id'] as String;
    _state.liveDriverName = trip['driver_display_name'] as String?;
    _state.liveCommuterName = trip['rider_display_name'] as String?;
    _state.liveTodaName = trip['toda_name'] as String?;
    if (!showsPhoto) {
      _counterpartAvatarTripId = null;
      _state.liveCounterpartAvatarUrl = null;
    } else if (!samePhoto) {
      _counterpartAvatarTripId = tripId;
      _state.liveCounterpartAvatarUrl = null;
      unawaited(_loadCounterpartAvatar(tripId));
    }
    final completion = trip['completion_available_at'] as String?;
    _state.completionAvailableAt = completion == null
        ? null
        : DateTime.tryParse(completion)?.toUtc();
    _state.riderConfirmedPickup = trip['rider_confirmed_pickup_at'] != null;
    _state.riderRequestedStop = trip['rider_requested_stop_at'] != null;

    final pickup = _coordinate(trip, 'pickup');
    final destination = _coordinate(trip, 'destination');
    if (pickup != null) {
      _state.hasPickup = true;
      _state.pickup = DemoPlace(
        id: 'live-pickup-${trip['id']}',
        name: trip['pickup_label'] as String? ?? 'Pickup',
        address: 'Live trip pickup',
        coordinate: pickup,
      );
    }
    if (destination != null) {
      _state.destination = DemoPlace(
        id: 'live-destination-${trip['id']}',
        name: trip['destination_label'] as String? ?? 'Destination',
        address: 'Live trip destination',
        coordinate: destination,
      );
    }

    if (_isDriver) {
      final next = driverStatusFor(status);
      if (next != null) _state.driverTrip.status = next;
      // The availability row goes offline when an offer is assigned, and that
      // emission can stop the heartbeat before the offer itself arrives.
      // Nothing else restarts it when the offer is declined, expires or is
      // cancelled, and dispatch skips a driver it has not heard from.
      if (next == DriverTripStatus.available) _ensureLocationUpdates();
    } else {
      final current = _state.activeBooking;
      // A new request owns its draft. A ride recovered from another
      // session needs its own route, passenger count and receipt.
      final requestedHere =
          current?.status == BookingStatus.draft &&
          _bookingKeys.containsKey(current);
      final booking = current != null && (sameTrip || requestedHere)
          ? current
          : _restoreBooking(trip);
      // The server prices the trip (it knows the rider's approved fare class);
      // the phone's own estimate must not outlive the request.
      booking.fareQuote = _serverFare(trip, booking.fareQuote);
      booking.pickupChargeCentavos =
          (((trip['pickup_fare'] as num?) ?? 0) * 100).round();
      booking.pickupDistanceMeters = (trip['pickup_distance_m'] as num?)
          ?.round();
      booking.driverAcceptedAt = DateTime.tryParse(
        trip['accepted_at'] as String? ?? '',
      )?.toUtc();
      booking.status = commuterStatusFor(status, previous: booking.status);
      if (status == 'completed') {
        booking.receiptReference = 'TRIP-${trip['id']}';
      }
      final driverId = trip['driver_id'] as String?;
      if (!matched || !sameMatch) {
        unawaited(_locationSubscription?.cancel());
        _locationSubscription = null;
        _state.clearLiveDriverLocation();
      }
      if (status == 'in_progress' && driverId != null) {
        _state.waitForDriverLocation();
      }
      if (matched && !sameMatch && driverId != null) {
        _subscribeToAvailability(driverId);
      }
    }
    _state.bookingChanged();
    notifyListeners();
    return true;
  }

  /// Best-effort only -- an avatar is cosmetic, never load-bearing, so any
  /// failure here (network, RLS denying an out-of-window trip that changed
  /// status between the caller reading it and this call landing, etc.)
  /// just leaves the initials fallback in place rather than surfacing an
  /// error anywhere. See trip_counterpart_avatar_path() in
  /// 20260906030000_trip_counterpart_avatar.sql for the actual scoping
  /// rules (participant-only, active-trip-statuses-only).
  Future<void> _loadCounterpartAvatar(String tripId) async {
    try {
      final path =
          await _client.rpc(
                'trip_counterpart_avatar_path',
                params: {'p_trip_id': tripId},
              )
              as String?;
      if (_disposed || path == null || _counterpartAvatarTripId != tripId) {
        return;
      }
      // Made once per trip, so it has to last the trip: at five minutes the
      // photo turned into initials partway through a longer ride.
      final url = await _client.storage
          .from('profile-photos')
          .createSignedUrl(path, 3600);
      if (_disposed || _counterpartAvatarTripId != tripId) return;
      _state.liveCounterpartAvatarUrl = url;
      // DemoState is a separate ChangeNotifier from this repository --
      // every screen that reads liveCounterpartAvatarUrl listens to
      // DemoState (ListenableBuilder(listenable: state, ...)), not to this
      // repository directly, so bookingChanged() (DemoState's own
      // notifyListeners()) is what actually triggers a rebuild here. Same
      // reasoning _applyTrip already follows for every other live* field.
      _state.bookingChanged();
      notifyListeners();
    } catch (_) {
      // Swallow -- see the best-effort note above.
    }
  }

  DemoBooking _restoreBooking(Map<String, dynamic> trip) {
    final destination = _state.destination;
    if (destination == null) {
      throw StateError('The live trip has no valid destination.');
    }
    final localQuote = _fares.quote(
      distanceMeters: haversineDistanceMeters(
        _state.pickup.coordinate,
        destination.coordinate,
      ),
      rideType: RideType.special,
      passengerCount: (trip['passenger_count'] as num?)?.toInt() ?? 1,
      discountClass: trip['fare_class_at_booking'] == 'discounted'
          ? DiscountClass.discounted
          : DiscountClass.full,
    );
    final quote = _serverFare(trip, localQuote);
    final booking = DemoBooking.draft(
      pickupName: _state.pickup.name,
      destinationName: destination.name,
      rideType: RideType.special,
      passengerCount: (trip['passenger_count'] as num?)?.toInt() ?? 1,
      userFareClass: UserFareClass.regular,
      paymentMethod: PaymentMethod.cash,
      fareQuote: quote,
    );
    _state.activeBooking = booking;
    return booking;
  }

  /// [quote] with the amount the server put on [trip].
  static FareQuote _serverFare(Map<String, dynamic> trip, FareQuote quote) {
    final serverPesos = trip['final_fare'] ?? trip['fare_estimate'];
    if (serverPesos == null) return quote;
    final serverCentavos = ((serverPesos as num).toDouble() * 100).round();
    final systemFee = (((trip['system_fee'] as num?) ?? 0) * 100).round();
    final supplement = (((trip['service_supplement'] as num?) ?? 0) * 100)
        .round();
    final base = trip['base_trip_fare'] as num?;
    final baseCentavos = base == null ? serverCentavos : (base * 100).round();
    return FareQuote(
      unitFareCentavos: baseCentavos,
      partyTotalCentavos: serverCentavos,
      farePerPassengerCentavos: null,
      baseFareCentavos: quote.baseFareCentavos,
      additionalDistanceCentavos: baseCentavos - quote.baseFareCentavos,
      distanceMeters: quote.distanceMeters,
      chargeableKm: quote.chargeableKm,
      rideType: quote.rideType,
      passengerCount:
          (trip['passenger_count'] as num?)?.toInt() ?? quote.passengerCount,
      discountClass: quote.discountClass,
      fareMatrixVersion:
          trip['app_fare_version'] as String? ?? FareMatrix.version,
      createdAt: quote.createdAt,
      serviceSupplementCentavos: supplement,
      systemFeeCentavos: systemFee,
    );
  }

  GeoCoordinate? _coordinate(Map<String, dynamic> row, String prefix) {
    final lat = row['${prefix}_lat'] as num?;
    final lng = row['${prefix}_lng'] as num?;
    if (lat == null || lng == null) return null;
    return GeoCoordinate(latitude: lat.toDouble(), longitude: lng.toDouble());
  }

  void _subscribeToAvailability(String driverId) {
    unawaited(_locationSubscription?.cancel());
    _locationSubscription = _RideFeed(
      current: _sessionActive,
      open: () => _client
          .from('driver_availability')
          .stream(primaryKey: ['driver_id'])
          .eq('driver_id', driverId),
      changed: notifyListeners,
      receive: (rows) {
        if (_disposed || rows.isEmpty) return;
        final row = rows.first;
        final latitude = row['latitude'] as num?;
        final longitude = row['longitude'] as num?;
        // The driver's own row may be an old echo after reconnect. Only
        // device fixes can enable the driver's proximity controls.
        if (!_isDriver && latitude != null && longitude != null) {
          _state.recordLiveDriverLocation(
            GeoCoordinate(
              latitude: latitude.toDouble(),
              longitude: longitude.toDouble(),
            ),
            driverId: driverId,
            updatedAt: (row['last_seen_at'] ?? row['updated_at']) as String?,
          );
        }
        if (_isDriver &&
            _activeTrip == null &&
            _state.driverTrip.status != DriverTripStatus.incoming) {
          _state.driverTrip.status = row['is_online'] == true
              ? DriverTripStatus.available
              : DriverTripStatus.offline;
          if (_state.driverTrip.isOnline) {
            _ensureLocationUpdates();
          } else {
            _stopLocationUpdates();
          }
        }
        _state.driverChanged();
        notifyListeners();
      },
    );
  }

  /// "Current location" means nothing to the driver (found in the live
  /// beta test), so a GPS pickup is sent as the nearest street or place
  /// name. The driver also gets the exact pin on the map either way.
  Future<String> _pickupLabelForDriver() async {
    final pickup = _state.pickup;
    // A Google place is described in the rider's own words (DemoPlace.riderText).
    if (pickup.id.startsWith('google:')) return pickup.riderLabel('Pickup');
    if (pickup.id != 'gps') return pickup.name;
    GeocodedPlace? place;
    try {
      place = await _geocoding
          ?.reverse(pickup.coordinate)
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // A slow or failed lookup must not block the booking.
    }
    return place?.name ?? "Rider's GPS pin";
  }

  Future<void> requestRide(DemoBooking booking) async {
    if (booking.rideType != RideType.special ||
        booking.paymentMethod != PaymentMethod.cash) {
      throw StateError(
        'Connected testing currently supports Special + Cash only.',
      );
    }
    final destination = _state.destination;
    if (destination == null) throw StateError('Choose a destination first.');
    final now = DateTime.now();
    if (!destination.googleCoordinateIsFresh(now) ||
        !_state.pickup.googleCoordinateIsFresh(now)) {
      throw StateError('Choose your places again before booking.');
    }
    final destinationLabel = destination.id.startsWith('google:')
        ? destination.riderLabel('Destination')
        : destination.name;
    final idempotencyKey = _bookingKeys.putIfAbsent(booking, _uuid.v4);
    // Snapshot what the rider reviewed before any async lookups. The server
    // rejects a changed policy and prices the party before offering the ride.
    final reviewedAppFare = booking.fareQuote.systemFeeCentavos > 0;
    final passengerCount = booking.passengerCount;
    final pickupLabel = await _pickupLabelForDriver();
    final dynamic result;
    try {
      result = await _client.rpc(
        'request_ride',
        params: {
          'p_pickup_lat': _state.pickup.coordinate.latitude,
          'p_pickup_lng': _state.pickup.coordinate.longitude,
          'p_destination_lat': destination.coordinate.latitude,
          'p_destination_lng': destination.coordinate.longitude,
          'p_pickup_label': pickupLabel,
          'p_destination_label': destinationLabel,
          'p_idempotency_key': idempotencyKey,
          'p_passenger_count': passengerCount,
          'p_expected_app_fare': reviewedAppFare,
        },
      );
    } on PostgrestException catch (error) {
      // request_ride picks its SQLSTATEs deliberately: 22023 for a rejected
      // business rule (outside the service area, bad coordinates, a booking key
      // that belongs to someone else) and 42501 for a privilege refusal. Those
      // messages are written to be read by a commuter, so they are passed
      // through. Anything else is an unplanned database error that can name
      // columns and constraints, so it gets generic text instead.
      throw switch (error.code) {
        '22023' || '42501' when error.message.isNotEmpty =>
          ApiRejectedException(error.message),
        // trips_one_active_per_rider: a ride left running, for example after
        // the app was closed while it was still searching.
        '23505' => const ApiRejectedException(
          'You already have a ride in progress. Resume it from Home.',
        ),
        _ => const ApiUnexpectedException(),
      };
    }
    _applyTrip(_row(result));
  }

  Future<void> retryDispatch() async {
    final trip = _activeTrip;
    if (trip == null || trip['status'] != 'searching_driver') return;
    final result = await _client.rpc(
      'retry_dispatch',
      params: {'p_trip_id': trip['id']},
    );
    if (_state.liveTripId == trip['id']) _applyTrip(_row(result));
  }

  Future<void> setDriverOnline(bool online) async {
    final tripId = _state.liveTripId;
    bool stillIdle() =>
        _ownsDriverSession &&
        _state.liveTripId == tripId &&
        (_state.driverTrip.status == DriverTripStatus.offline || _idleDriver);
    // A restored offer or active trip takes precedence over this toggle.
    if (!stillIdle()) return;
    LocationFix? fix;
    if (online) fix = await readDriverFix();
    if (!stillIdle()) return;
    if (fix?.isCoarse ?? false) {
      throw const LocationFailure(
        LocationFailureReason.unavailable,
        'GPS is too approximate to go online. Enable precise location and try again.',
      );
    }
    final coordinate = online ? fix?.coordinate : null;
    final result = await _client.rpc(
      'set_driver_availability',
      params: {
        'p_online': online,
        'p_lat': coordinate?.latitude,
        'p_lng': coordinate?.longitude,
      },
    );
    if (!stillIdle()) return;
    _row(result); // Require a valid availability response before switching.
    _state.clearLiveDriverLocation();
    _state.driverTrip.status = online
        ? DriverTripStatus.available
        : DriverTripStatus.offline;
    _heartbeatAccepted();
    if (online) {
      // Reuse the entry fix for the immediate heartbeat if it is still fresh.
      _startLocationUpdates(
        initialFix:
            fix != null &&
                DateTime.now().difference(fix.timestamp).abs() <=
                    _locationInterval()
            ? fix
            : null,
      );
    } else {
      _stopLocationUpdates();
    }
    _state.driverChanged();
    notifyListeners();
  }

  Future<void> acceptRide() => _tripAction('accept_ride');
  Future<void> declineRide() => _tripAction('decline_ride');
  Future<void> expireRide() => _tripAction('expire_ride');
  Future<void> cancelRide() => _tripAction('cancel_ride');

  /// Driver cancel before the trip starts. The server requires one of the
  /// [driverCancelReasons] keys, stores it on the trip and logs it for
  /// TODA/LGU review; drivers can no longer use [cancelRide].
  Future<void> cancelRideAsDriver(String reason) async {
    final tripId = _state.liveTripId;
    if (tripId == null) throw StateError('There is no active server trip.');
    final result = await _client.rpc(
      'cancel_ride_as_driver',
      params: {'p_trip_id': tripId, 'p_reason': reason},
    );
    if (_state.liveTripId != tripId || !_applyTrip(_row(result))) return;
    try {
      await finishDriverTrip();
    } on Exception {
      // The ride is cancelled either way. The driver stays Offline and can
      // switch Online by hand.
    }
  }

  /// Closes a finished or cancelled trip and puts the driver back online.
  ///
  /// The server sets a driver offline when a trip completes, and the app used
  /// to keep showing Online without ever telling the server, so the driver
  /// silently stopped receiving offers. Offline is shown first and Online only
  /// once set_driver_availability agrees. Throws what [setDriverOnline] throws.
  Future<void> finishDriverTrip() async {
    _activeTrip = null;
    if (_state.driverTrip.status == DriverTripStatus.completed) {
      _state.finishDriverTrip();
    } else {
      // Otherwise a late trips emission re-selects the closed trip.
      _state.liveTripId = null;
    }
    _showOffline();
    await setDriverOnline(true);
  }

  void _showOffline() {
    _stopLocationUpdates();
    _heartbeatStale = false;
    _state.driverTrip.status = DriverTripStatus.offline;
    _state.driverChanged();
    notifyListeners();
  }

  /// Server reason key -> what the driver reads. Keep in sync with
  /// cancel_ride_as_driver (migration 20260928050000).
  static const driverCancelReasons = <String, String>{
    'passenger_no_show': 'Passenger did not show up',
    'cannot_reach_pickup': "I can't reach the pickup",
    'vehicle_problem': 'Vehicle problem',
    'safety_concern': 'Safety concern',
  };

  /// Columns a receipt and a trip-history row read. Kept explicit so a page
  /// of history never pulls GPS or other live columns.
  static const tripSummaryColumns =
      'id, status, rider_id, driver_id, requested_at, completed_at, '
      'pickup_label, destination_label, final_fare, fare_estimate, '
      'system_fee, service_supplement, base_trip_fare, pickup_fare, '
      'pickup_distance_m, receipt_ref, ride_type, payment_method';

  DriverEarnings? _earnings;

  /// The last earnings totals the server gave this session, if any.
  DriverEarnings? get lastEarnings => _earnings;

  /// Earnings totals for the signed-in driver from the server
  /// (`driver_earnings_summary`), with "today" as the phone's own local day.
  Future<DriverEarnings> loadEarningsSummary({DateTime? now}) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) throw StateError('Not signed in.');
    final local = (now ?? DateTime.now()).toLocal();
    final start = DateTime(local.year, local.month, local.day);
    final end = DateTime(local.year, local.month, local.day + 1);
    final rows = await _client.rpc(
      'driver_earnings_summary',
      params: {
        'p_day_start': start.toUtc().toIso8601String(),
        'p_day_end': end.toUtc().toIso8601String(),
      },
    );
    final row = (rows as List).first as Map<String, dynamic>;
    final earnings = DriverEarnings(
      todayCentavos: (row['today_centavos'] as num).toInt(),
      todayTrips: (row['today_trips'] as num).toInt(),
      totalCentavos: (row['total_centavos'] as num).toInt(),
      totalTrips: (row['total_trips'] as num).toInt(),
    );
    if (!_disposed && _client.auth.currentUser?.id == userId) {
      _earnings = earnings;
    }
    return earnings;
  }

  /// One of the signed-in user's trips by id, from the list when it is there
  /// and from the server otherwise, for a receipt of an older trip.
  Future<Map<String, dynamic>?> tripById(String tripId) async {
    for (final row in _trips) {
      if (row['id'] == tripId) return row;
    }
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return null;
    final row = await _client
        .from('trips')
        .select(tripSummaryColumns)
        .eq('id', tripId)
        .eq(_isDriver ? 'driver_id' : 'rider_id', userId)
        .maybeSingle();
    if (_disposed || _client.auth.currentUser?.id != userId) return null;
    return row == null ? null : Map.unmodifiable(row);
  }

  /// The signed-in user's open trips and the trips they completed in the
  /// last 30 days, for the chat list, which keeps a finished trip's
  /// conversation for 30 days whether or not the live list still holds it.
  Future<List<Map<String, dynamic>>> loadRecentTrips({DateTime? now}) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return const [];
    final cutoff = (now ?? DateTime.now()).toUtc().subtract(
      const Duration(days: 30),
    );
    final rows = await _client
        .from('trips')
        .select(
          '$tripSummaryColumns, rider_display_name, driver_display_name, toda_name',
        )
        .eq(_isDriver ? 'driver_id' : 'rider_id', userId)
        .or(
          'completed_at.gte.${cutoff.toIso8601String()},'
          'status.in.(accepted,driver_en_route,arrived,in_progress,emergency_reported)',
        )
        .order('requested_at', ascending: false)
        .order('id', ascending: false)
        .limit(recentTripsLimit);
    if (_disposed || _client.auth.currentUser?.id != userId) return const [];
    return [for (final row in rows) Map.unmodifiable(row)];
  }

  /// The most trips [loadRecentTrips] reads: more than 30 busy days.
  static const recentTripsLimit = 1000;

  /// How many trips one page of [loadTripHistoryPage] holds.
  static const tripHistoryPageSize = 30;

  /// A page of the signed-in user's trips, newest first, for the trips
  /// screen once it scrolls past what the live list holds.
  Future<List<Map<String, dynamic>>> loadTripHistoryPage(int offset) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return const [];
    final rows = await _client
        .from('trips')
        .select(tripSummaryColumns)
        .eq(_isDriver ? 'driver_id' : 'rider_id', userId)
        .order('requested_at', ascending: false)
        .order('id', ascending: false)
        .range(offset, offset + tripHistoryPageSize - 1);
    if (_disposed || _client.auth.currentUser?.id != userId) return const [];
    return [for (final row in rows) Map.unmodifiable(row)];
  }

  Future<String?> counterpartPhone(String tripId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return null;
    final phone =
        await _client.rpc(
              'trip_counterpart_phone',
              params: {'p_trip_id': tripId},
            )
            as String?;
    if (_disposed || _client.auth.currentUser?.id != userId) return null;
    return phone;
  }

  /// Token for the public tracking page of the rider's current trip. The
  /// server reuses an existing link, and refuses unverified accounts, other
  /// people's trips and trips that have ended.
  Future<String> createShareLink(String tripId) async {
    final owner = _client.auth.currentUser?.id;
    if (owner == null || _disposed || tripId != _state.liveTripId) {
      throw StateError('There is no active trip to share.');
    }
    final token =
        await _client.rpc(
              'create_ride_share_link',
              params: {'p_trip_id': tripId},
            )
            as String;
    if (_disposed ||
        _client.auth.currentUser?.id != owner ||
        tripId != _state.liveTripId) {
      throw StateError('The active trip changed.');
    }
    return token;
  }

  // Bind revocation to the trip the sheet opened for, even if it has ended.
  Future<void> revokeShareLink(String tripId) async {
    if (_disposed || _client.auth.currentUser == null) {
      throw StateError('Sign in to stop sharing.');
    }
    await _client.rpc('revoke_ride_share_link', params: {'p_trip_id': tripId});
  }

  Future<void> markArrived() => _tripAction('mark_arrived');

  Future<void> startTrip() => _tripAction('start_trip');

  Future<void> completeTrip() => _tripAction('complete_trip');

  /// The commuter's consent that lifts the driver's 100 m rule.
  Future<void> confirmDriverHere() => _tripAction('rider_confirm_pickup');
  Future<void> requestStopHere() => _tripAction('rider_request_stop');
  Future<void> cancelStopRequest() => _tripAction('rider_cancel_stop');

  /// The server checks the driver's last published GPS (at most 30 s old)
  /// against the pickup or drop-off, so send a current fix first. A failure
  /// here is not fatal: the action still runs and the server decides.
  Future<void> _publishBeforeProximityCheck() async {
    if (!_isDriver) return;
    try {
      await _publishLocation();
    } catch (_) {}
  }

  /// A best-effort fallback for a backgrounded driver's GPS. The server checks
  /// the same conditions; unsupported RPCs/offline fixes simply retry later.
  Future<void> checkRiderDestinationArrival() async {
    final tripId = _state.liveTripId;
    final destination = _state.destination?.coordinate;
    final age = _state.driverLocationSilence;
    if (!_sessionActive() ||
        _checkingRiderArrival ||
        _state.currentUser?.role != DemoRole.commuter ||
        _state.activeBooking?.status != BookingStatus.inProgress ||
        tripId == null ||
        tripId == _riderArrivalReportedTripId ||
        _state.completionAvailableAt != null ||
        destination == null ||
        age == null ||
        age <= const Duration(seconds: 30)) {
      return;
    }
    _checkingRiderArrival = true;
    try {
      final fix = await _location.automaticFix();
      // A new trip, completion or driver update may arrive while GPS resolves.
      final latestAge = _state.driverLocationSilence;
      if (!_sessionActive() ||
          _state.currentUser?.role != DemoRole.commuter ||
          _state.liveTripId != tripId ||
          _state.activeBooking?.status != BookingStatus.inProgress ||
          _state.completionAvailableAt != null ||
          latestAge == null ||
          latestAge <= const Duration(seconds: 30) ||
          !fix.accuracyMeters.isFinite ||
          fix.accuracyMeters < 0 ||
          fix.accuracyMeters > 50 ||
          haversineDistanceMeters(fix.coordinate, destination) > 100) {
        return;
      }
      final result = await _client.rpc(
        'rider_reached_destination',
        params: {
          'p_trip_id': tripId,
          'p_lat': fix.coordinate.latitude,
          'p_lng': fix.coordinate.longitude,
          'p_accuracy_meters': fix.accuracyMeters,
        },
      );
      if (!_sessionActive() || _state.liveTripId != tripId) return;
      _riderArrivalReportedTripId = tripId;
      if (_state.activeBooking?.status == BookingStatus.inProgress) {
        _applyTrip(_row(result));
      }
    } catch (_) {
      // No alert or connection error: arrival can still come from the driver.
    } finally {
      _checkingRiderArrival = false;
    }
  }

  Future<void> _tripAction(String name) async {
    final tripId = _state.liveTripId;
    if (tripId == null) throw StateError('There is no active server trip.');
    bool current() => _sessionActive() && _state.liveTripId == tripId;
    if (name == 'mark_arrived' || name == 'complete_trip') {
      await _publishBeforeProximityCheck();
    }
    if (!current()) return;
    final result = await _client.rpc(name, params: {'p_trip_id': tripId});
    if (!current() || !_applyTrip(_row(result))) return;
    if (name == 'accept_ride' || name == 'start_trip') _startLocationUpdates();
    if (name == 'complete_trip' || name == 'cancel_ride') {
      _stopLocationUpdates();
    }
  }

  void _stopLocationUpdates() {
    _locationSession++;
    _locationTicker?.cancel();
    _locationTicker = null;
    _publishedGps = null;
    _sampleInFlight = null;
    _driverFixInFlight = null;
    // A request that already reached the network cannot be cancelled. Keep
    // that write in flight until it settles, even across an offline/online
    // transition, rather than starting a second routine location write.
  }

  bool get _ownsDriverSession =>
      !_disposed &&
      _isDriver &&
      _gpsOwner != null &&
      _gpsOwner == _client.auth.currentUser?.id &&
      _client.auth.currentUser?.email?.toLowerCase() ==
          _state.currentUser?.email.toLowerCase();

  bool get _idleDriver =>
      _state.driverTrip.status == DriverTripStatus.available ||
      _state.driverTrip.status == DriverTripStatus.declined;

  bool get _canPublish =>
      _ownsDriverSession &&
      // A stale or misrouted row is not even a reason to sample locally.
      (_idleDriver ||
          _activeTrip == null ||
          (_activeTrip?['id'] == _state.liveTripId &&
              _activeTrip?['driver_id'] == _gpsOwner)) &&
      (_tracking?.canSample ?? true) &&
      _state.driverTrip.isOnline &&
      _state.driverTrip.status != DriverTripStatus.completed;

  // Only an accepted pickup or active ride can outlive the activity.
  // A reconnect must also belong to this signed-in driver.
  String? get _trackingTrip {
    if (!_ownsDriverSession ||
        _state.liveTripId == null ||
        _activeTrip?['id'] != _state.liveTripId ||
        _activeTrip?['driver_id'] != _gpsOwner ||
        !sharesLiveDetails(_activeTrip?['status'] as String?)) {
      return null;
    }
    return switch (_state.driverTrip.status) {
      DriverTripStatus.accepted ||
      DriverTripStatus.arrivedAtPickup ||
      DriverTripStatus.inProgress => _state.liveTripId,
      _ => null,
    };
  }

  void _trackingChanged() {
    if (!_disposed) _state.driverChanged();
  }

  // A restored active trip may arrive before its availability row.
  void _syncDriverPublisher() {
    final trip = _trackingTrip;
    if (_publisherTrip != trip) {
      // Retire pending reads and clear the old position on any platform.
      _publisherTrip = trip;
      _stopLocationUpdates();
      _state.clearLiveDriverLocation();
    }
    final tracking = _tracking;
    if (tracking != null) {
      tracking.sync(trip);
      _state.driverGpsForegroundOnly = tracking.foregroundOnly;
    }
    if (_canPublish) {
      _ensureLocationUpdates();
    } else if (_locationTicker != null) {
      _stopLocationUpdates();
      _state.clearLiveDriverLocation();
    }
  }

  void _startLocationUpdates({LocationFix? initialFix}) {
    if (!_canPublish) return;
    _lastHeartbeatOk ??= DateTime.now();
    _scheduleNextLocationUpdate();
    unawaited(_refreshLocation(initialFix: initialFix));
  }

  void _ensureLocationUpdates() {
    if (_canPublish && _locationTicker == null) _startLocationUpdates();
  }

  void _heartbeatAccepted() {
    _lastHeartbeatOk = DateTime.now();
    _heartbeatStale = false;
  }

  /// Adaptive publish cadence instead of one fixed interval: a driver just
  /// waiting online costs battery and database writes for no dispatch
  /// benefit, while an approaching or in-progress trip needs a tighter fix
  /// so the rider sees a responsive marker. Self-reschedules each cycle so
  /// the interval always reflects the current trip status.
  Duration _locationInterval() {
    switch (_state.driverTrip.status) {
      case DriverTripStatus.accepted:
      case DriverTripStatus.arrivedAtPickup:
        return const Duration(seconds: 5);
      case DriverTripStatus.inProgress:
        return const Duration(seconds: 4);
      case DriverTripStatus.available:
      default:
        return const Duration(seconds: 15);
    }
  }

  void _scheduleNextLocationUpdate() {
    _locationTicker?.cancel();
    if (!_canPublish) {
      _stopLocationUpdates();
      return;
    }
    final session = _locationSession;
    _locationTicker = Timer(_locationInterval(), () async {
      await _refreshLocation();
      if (_locationSession == session) _scheduleNextLocationUpdate();
    });
  }

  /// Android may suspend timers or revoke access while the app is paused.
  /// Recheck without prompting before re-enabling proximity controls.
  void resumeDriverGps() {
    if (!_canPublish) return;
    _publishedGps = null;
    _state.clearLiveDriverLocation();
    _startLocationUpdates();
    _state.driverChanged();
  }

  /// Refresh the dashboard GPS now. A held write must not block this read.
  Future<void> refreshDriverGps() async {
    if (!_canPublish) return;
    final session = _locationSession;
    try {
      final fix = await readDriverFix();
      if (_isCurrentLocationSession(session)) {
        await _refreshLocation(initialFix: fix);
      }
    } on LocationFailure catch (failure) {
      _driverFixFailed(session, failure);
    }
  }

  void _driverFixFailed(int session, LocationFailure failure) {
    if (!_isCurrentLocationSession(session)) return;
    _publishedGps = (fix: null, error: failure);
    _state.clearLiveDriverLocation();
    final trip = _trackingTrip;
    if (trip != null &&
        (failure.reason == LocationFailureReason.permissionDenied ||
            failure.reason == LocationFailureReason.permissionDeniedForever ||
            failure.reason == LocationFailureReason.serviceDisabled)) {
      _tracking?.unavailable(trip);
    }
    _state.driverChanged();
  }

  Future<void> _refreshLocation({LocationFix? initialFix}) async {
    if (!_canPublish) return;
    final session = _locationSession;
    // If the network is slow, skip the write this tick, not the device fix.
    // Do not enqueue old fixes for replay when the network returns.
    if (_publishInFlight == null) {
      unawaited(_publishLocation(initialFix: initialFix));
    }
    await _sampleLocation(session, initialFix);
    _updateHeartbeatStale(session);
  }

  @visibleForTesting
  Future<void> publishLocationNow() => _publishLocation();

  /// Feeds rows to the trips stream handler, as a reconnect re-fetch would.
  @visibleForTesting
  void receiveTripsForTest(List<Map<String, dynamic>> rows) =>
      _receiveTrips(rows);

  bool _isCurrentLocationSession(int session) =>
      _canPublish && session == _locationSession;

  Future<LocationFix?> _sampleLocation(int session, LocationFix? initialFix) {
    if (!_isCurrentLocationSession(session)) return Future.value();
    return _sampleInFlight ??= _sampleLocationOnce(session, initialFix)
        .whenComplete(() {
          if (session == _locationSession) _sampleInFlight = null;
        });
  }

  Future<LocationFix?> _sampleLocationOnce(
    int session,
    LocationFix? initialFix,
  ) async {
    try {
      if (_tracking case final tracking? when tracking.needsNativeCheck) {
        if (!await tracking.checkBackgroundAccess() ||
            !_isCurrentLocationSession(session)) {
          return null;
        }
      }
      // Await even the initial fix so _sampleInFlight is installed before
      // notifying listeners.
      final fix = await (initialFix == null
          ? readDriverFix(automatic: true)
          : Future.value(initialFix));
      if (!_isCurrentLocationSession(session)) return null;
      _publishedGps = (fix: fix, error: null);
      _state.liveDriverLocation = fix.isCoarse ? null : fix.coordinate;
      _state.driverChanged();
      return fix;
    } on LocationFailure catch (failure) {
      _driverFixFailed(session, failure);
      return null;
    } on Exception {
      _driverFixFailed(
        session,
        const LocationFailure(
          LocationFailureReason.unavailable,
          'Location is unavailable right now.',
        ),
      );
      return null;
    }
  }

  /// One publish at a time: a caller arriving mid-publish waits for that one
  /// instead of returning early, so an action that needs a current fix on the
  /// server (arrival, completion) never runs ahead of it.
  Future<void> _publishLocation({LocationFix? initialFix}) {
    if (!_canPublish) return Future.value();
    final session = _locationSession;
    final pending = _publishInFlight;
    if (pending != null) {
      if (_publishingSession == session) return pending;
      // A proximity action in a new session must not join the old session's
      // result. Routine ticks never queue; they still sample GPS independently.
      return pending.then((_) async {
        if (_isCurrentLocationSession(session)) await _publishLocation();
      });
    }
    _publishingSession = session;
    return _publishInFlight = _publishLocationOnce(session, initialFix)
        .whenComplete(() {
          _publishInFlight = null;
          _publishingSession = null;
        });
  }

  Future<void> _publishLocationOnce(
    int session,
    LocationFix? initialFix,
  ) async {
    var idle = false;
    String? publishedTrip;
    try {
      final fix = await _sampleLocation(session, initialFix);
      if (!_isCurrentLocationSession(session) || fix == null || fix.isCoarse) {
        return;
      }
      if (_tracking case final tracking? when tracking.needsNativeCheck) {
        // A slow GPS fix may have straddled expiry, logout or revocation.
        if (!await tracking.checkBackgroundAccess() ||
            !_isCurrentLocationSession(session)) {
          return;
        }
      }
      idle = _idleDriver;
      final tripId = _state.liveTripId;
      if (tripId == null || idle) {
        await _client.rpc(
          'set_driver_availability',
          params: {
            'p_online': true,
            'p_lat': fix.coordinate.latitude,
            'p_lng': fix.coordinate.longitude,
          },
        );
      } else {
        publishedTrip = tripId;
        await _client.rpc(
          'publish_driver_location',
          params: {
            'p_trip_id': tripId,
            'p_lat': fix.coordinate.latitude,
            'p_lng': fix.coordinate.longitude,
            'p_accuracy_meters': fix.accuracyMeters,
          },
        );
      }
      if (_isCurrentLocationSession(session)) {
        if (publishedTrip != null) _tracking?.accepted(publishedTrip);
        final wasStale = _heartbeatStale;
        _heartbeatAccepted();
        if (wasStale) {
          _state.driverChanged();
          notifyListeners();
        }
      }
    } on PostgrestException catch (error) {
      if (publishedTrip != null &&
          _isCurrentLocationSession(session) &&
          const {
            '42501',
            '22023',
            'P0002',
            // Invalid, absent, or rejected bearer claims respectively.
            'PGRST301',
            'PGRST302',
            'PGRST303',
          }.contains(error.code)) {
        _tracking?.rejected(publishedTrip);
      }
      // 42501 on the idle heartbeat means the server will not have this driver
      // online at all (suspended, approval withdrawn). Anything
      // else, such as the 22023 a heartbeat gets while an offer is being
      // assigned, is left for the next tick.
      if (_isCurrentLocationSession(session) &&
          idle &&
          _idleDriver &&
          error.code == '42501') {
        _showOffline();
      }
    } on Exception {
      // A missed foreground GPS fix must not end or rewrite the server trip.
    } finally {
      _updateHeartbeatStale(session);
    }
  }

  void _updateHeartbeatStale(int session) {
    if (!_isCurrentLocationSession(session)) return;
    final lastOk = _lastHeartbeatOk;
    final stale =
        _state.driverTrip.status == DriverTripStatus.available &&
        lastOk != null &&
        DateTime.now().difference(lastOk) > const Duration(seconds: 60);
    if (stale != _heartbeatStale) {
      _heartbeatStale = stale;
      _state.driverChanged();
      notifyListeners();
    }
  }

  /// How long an SOS waits for a GPS fix before it is sent without one.
  @visibleForTesting
  static Duration sosLocationWait = const Duration(seconds: 4);

  final DateTime? Function()? _rideNow;

  // A lost reply leaves a key for this exact request in this account's
  // repository. Neither a later trip nor a changed reason inherits it.
  final _sosKeys = <(String, String), String>{};

  Future<void> createSafetyReport(
    String reason, {
    required String tripId,
    bool retry = false,
  }) async {
    final request = (tripId, reason);
    final pending = _sosKeys[request];
    if (!_sessionActive() || (retry && pending == null)) {
      throw StateError('Safety report unavailable.');
    }
    final key = pending ?? _uuid.v4();

    void checkTrip() {
      if (!_sessionActive()) throw StateError('Safety report session ended.');
      if (retry) {
        if (_sosKeys[request] != key) throw StateError('Retry unavailable.');
        return;
      }
      // A feed opened before the terminal RPC may arrive empty during
      // GPS lookup. The RPC result is still authoritative for this ID.
      final row =
          _trips.where((t) => t['id'] == tripId).firstOrNull ??
          (_activeTrip?['id'] == tripId ? _activeTrip : null);
      if (row != null) {
        if (row[_isDriver ? 'driver_id' : 'rider_id'] != _gpsOwner) {
          throw StateError('Safety report unavailable.');
        }
        if (EndedTrip.fromRow(row)?.isOpen(_rideNow?.call()) == true) return;
        if (row['status'] != 'in_progress' &&
            row['status'] != 'emergency_reported') {
          throw StateError('Safety report unavailable.');
        }
      }
      if (tripId != _state.liveTripId) throw StateError('Trip changed.');
    }

    checkTrip();
    LocationFix? fix;
    try {
      // Never ask for permission or wait the full GPS timeout here: a weak
      // fix used to hold the report back for up to 12 seconds.
      fix = await _location.automaticFix().timeout(sosLocationWait);
    } on LocationFailure {
      // A safety report must still be delivered if GPS is temporarily denied.
    } on TimeoutException {
      // Or slow.
    }
    // Reserve only when a write can actually reach the server.
    checkTrip();
    if (_sosKeys.putIfAbsent(request, () => key) != key) {
      throw StateError('Safety report already in progress.');
    }
    try {
      await _client
          .rpc(
            'create_sos_report',
            params: {
              'p_trip_id': tripId,
              'p_reason': reason,
              'p_lat': fix?.coordinate.latitude,
              'p_lng': fix?.coordinate.longitude,
              'p_accuracy_meters': fix?.accuracyMeters,
              'p_idempotency_key': key,
            },
          )
          .timeout(const Duration(seconds: 20));
    } on PostgrestException catch (error) {
      if (error.code == '22023' || error.code == '42501') {
        _sosKeys.remove(request);
      }
      rethrow;
    }
    _sosKeys.remove(request);
  }

  Future<void> createComplaint(
    String tripId,
    String category,
    String description,
  ) async {
    if (tripId.trim().isEmpty) {
      throw StateError('Complaints require an active or completed trip.');
    }
    await _client.rpc(
      'create_complaint',
      params: {
        'p_trip_id': tripId,
        'p_category': category,
        'p_description': description,
        'p_idempotency_key': _uuid.v4(),
      },
    );
  }

  /// Asks never to be matched with the other person on [tripId] again.
  Future<void> blockCounterpart(String tripId) => _client
      .rpc('block_trip_counterpart', params: {'p_trip_id': tripId})
      .timeout(const Duration(seconds: 15));

  Future<void> submitRating({required int stars, String? comment}) async {
    final tripId = _state.liveTripId;
    if (tripId == null) {
      throw StateError('Ratings require a completed trip.');
    }
    await _client.rpc(
      'submit_trip_rating',
      params: {'p_trip_id': tripId, 'p_stars': stars, 'p_comment': comment},
    );
  }

  Future<void> reportTripChat({
    required String tripId,
    required String reason,
  }) async {
    if (reason.trim().isEmpty) {
      throw StateError('Describe why this conversation is being reported.');
    }
    await _client.rpc(
      'report_trip_chat',
      params: {
        'p_trip_id': tripId,
        'p_reason': reason.trim(),
        'p_consent': true,
      },
    );
  }

  Map<String, dynamic> _row(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is List && value.isNotEmpty && value.first is Map) {
      return Map<String, dynamic>.from(value.first as Map);
    }
    throw const FormatException('The server returned an invalid response.');
  }

  bool _sessionActive() =>
      !_disposed &&
      _gpsOwner != null &&
      _client.auth.currentUser?.id == _gpsOwner;

  @override
  void dispose() {
    _disposed = true;
    _state.removeListener(_syncDriverPublisher);
    unawaited(_authChanges?.cancel());
    _tracking?.removeListener(_trackingChanged);
    _tracking?.dispose();
    _stopLocationUpdates();
    unawaited(_tripSubscription.cancel());
    unawaited(_locationSubscription?.cancel());
    super.dispose();
  }
}

// Supabase 2.14 closes the entire stream if its initial or reconnect
// snapshot fails. Only retry terminal closures. An open realtime channel
// already handles its own reconnects.
class _RideFeed {
  _RideFeed({
    required this.current,
    required this.open,
    required this.receive,
    required this.changed,
  }) {
    _listen();
  }

  final bool Function() current;
  final Stream<PostgrestList> Function() open;
  final void Function(PostgrestList) receive;
  final VoidCallback changed;
  StreamSubscription<PostgrestList>? _subscription;
  Timer? _retry;
  bool _cancelled = false;
  bool failed = false;
  int _delaySeconds = 1;

  void _fail() {
    if (_cancelled || !current() || failed) return;
    failed = true;
    changed();
  }

  void _listen() {
    if (_cancelled || !current()) return;
    _subscription = open().listen(
      (rows) {
        if (_cancelled || !current()) return;
        _delaySeconds = 1;
        final recovered = failed;
        failed = false;
        receive(rows);
        if (recovered && rows.isEmpty && !_cancelled && current()) changed();
      },
      onError: (Object _) => _fail(),
      onDone: () {
        if (_cancelled || !current()) return;
        final base = _delaySeconds * 1000;
        _retry = Timer(
          Duration(milliseconds: base + Random().nextInt(base)),
          _listen,
        );
        if (_delaySeconds < 32) _delaySeconds *= 2;
        _fail();
      },
    );
  }

  Future<void> cancel() async {
    _cancelled = true;
    _retry?.cancel();
    await _subscription?.cancel();
  }
}

/// Earnings totals for one driver, in centavos, from the server.
@immutable
class DriverEarnings {
  const DriverEarnings({
    required this.todayCentavos,
    required this.todayTrips,
    required this.totalCentavos,
    required this.totalTrips,
  });

  final int todayCentavos;
  final int todayTrips;
  final int totalCentavos;
  final int totalTrips;
}
