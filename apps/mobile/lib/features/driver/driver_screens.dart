import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/widgets/rated_avatar.dart';
import '../../core/widgets/resizable_modal_sheet.dart';
import '../../core/widgets/trip_call_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../app/theme/app_colors.dart';
import '../../core/geo/haversine.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../app/mobile_settings.dart';
import '../../config/app_config.dart';
import '../../core/widgets/arang_dialog.dart';
import '../../core/widgets/arang_ui.dart';
import '../../core/format/money_format.dart';
import '../../core/widgets/map/live_map_view.dart';
import '../../core/widgets/map/route_preview_map.dart';
import '../../core/widgets/section_card.dart';
import '../../core/nav/external_navigation.dart';
import '../../core/widgets/sos_hold_button.dart';
import '../trip/after_trip_sos.dart';
import '../trip/trip_safety_report.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/remote/ride_time_client.dart';
import '../../data/repositories/location_repository.dart';
import '../../data/remote/supabase_ride_repository.dart';
import '../../demo/demo_simulation.dart';
import '../../domain/fare/fare_matrix.dart';
import '../../domain/state/driver_trip_state_machine.dart';
import '../../domain/models/demo_user.dart';
import 'driver_documents_card.dart';

final driverScreenAwakeProvider = Provider<Future<void> Function(bool)>(
  (ref) =>
      (enabled) => WakelockPlus.toggle(enable: enabled),
);

/// Prefer API time so delayed delivery does not extend a live offer.
/// Without a sample, count the server-granted window from local receipt.
/// Only fall back to the device clock alone when those times are missing.
@visibleForTesting
int offerSecondsLeft({
  required String? acceptBy,
  required String? assignedAt,
  required DateTime? seenAt,
  required DateTime now,
  DateTime? serverNow,
}) {
  const window = 30;
  final deadline = acceptBy == null ? null : DateTime.tryParse(acceptBy);
  if (deadline == null) return window;
  final assigned = assignedAt == null ? null : DateTime.tryParse(assignedAt);
  if (serverNow == null && assigned != null && seenAt != null) {
    final granted = deadline.difference(assigned).inSeconds.clamp(0, window);
    return (granted - now.difference(seenAt).inSeconds).clamp(0, window);
  }
  return (deadline.difference(serverNow ?? now.toUtc()).inMilliseconds / 1000)
      .ceil()
      .clamp(0, window);
}

/// Width one trip action button needs for its icon and label at 1x text.
@visibleForTesting
const tripActionMinWidth = 104.0;

class DriverHomeScreen extends ConsumerStatefulWidget {
  const DriverHomeScreen({super.key});

  @override
  ConsumerState<DriverHomeScreen> createState() => _DriverHomeScreenState();
}

class _DriverHomeScreenState extends ConsumerState<DriverHomeScreen>
    with WidgetsBindingObserver {
  final _mapController = LiveMapViewController();
  Timer? _countdownTimer;
  (Object?, Object?)? _offerKey;
  Timer? _completionTicker;
  DemoSimulationRun? _requestRun;
  int _secondsRemaining = 30;
  VoidCallback? _removeLiveStateListener;
  bool _actionPending = false;
  bool _expirePending = false;
  Timer? _gpsTimer;
  LocationFix? _offlineFix;
  LocationFailure? _offlineError;
  bool _gpsForeground = false;
  bool _wasPaused = false;
  DemoUser? _offlineOwner;
  bool _locating = false;
  bool _screenAwakeRequested = false;
  late final Future<void> Function(bool) _setScreenAwake;
  Future<void> _screenAwakeUpdate = Future<void>.value();
  VoidCallback? _removeDashboardListeners;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      _gpsForeground =
          lifecycle == null || lifecycle == AppLifecycleState.resumed;
      _syncDashboardGps();
    });
    final state = ref.read(demoStateProvider);
    _setScreenAwake = ref.read(driverScreenAwakeProvider);
    state.addListener(_syncScreenAwake);
    state.addListener(_syncDashboardGps);
    _removeDashboardListeners = () {
      state.removeListener(_syncScreenAwake);
      state.removeListener(_syncDashboardGps);
    };
    _syncScreenAwake();
    if (ref.read(liveRideRepositoryProvider) != null) {
      state.addListener(_handleLiveDriverState);
      _removeLiveStateListener = () {
        state.removeListener(_handleLiveDriverState);
      };
      _handleLiveDriverState();
    } else if (state.driverTrip.status == DriverTripStatus.incoming) {
      _startCountdown();
    } else if (state.driverTrip.status == DriverTripStatus.available) {
      _scheduleRequest();
    }
  }

  void _syncScreenAwake() {
    final state = ref.read(demoStateProvider);
    final active =
        state.currentUser?.role == DemoRole.driver &&
        (state.driverTrip.status == DriverTripStatus.accepted ||
            state.driverTrip.status == DriverTripStatus.arrivedAtPickup ||
            state.driverTrip.status == DriverTripStatus.inProgress);
    _requestScreenAwake(active);
  }

  void _requestScreenAwake(bool enabled, {bool force = false}) {
    if (_screenAwakeRequested == enabled && !force) return;
    _screenAwakeRequested = enabled;
    // Serialize platform calls so a late enable cannot outlive sign-out/dispose.
    _screenAwakeUpdate = _screenAwakeUpdate
        .then((_) => _setScreenAwake(enabled))
        .catchError((Object error) {
          debugPrint('Could not update driver screen wake lock: $error');
        });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _screenAwakeRequested) {
      _requestScreenAwake(true, force: true);
    }
    if (state == AppLifecycleState.paused) _wasPaused = true;
    _gpsForeground = state == AppLifecycleState.resumed;
    if (_gpsForeground && _wasPaused) {
      _wasPaused = false;
      _dashboardPublisher?.resumeDriverGps();
    }
    if (_gpsForeground &&
        ref.read(demoStateProvider).currentUser?.isDemoAccount == false) {
      // A review may have happened while the app was in the background.
      ref.invalidate(driverRecordsProvider);
    }
    _syncDashboardGps();
  }

  SupabaseRideRepository? get _dashboardPublisher {
    final state = ref.read(demoStateProvider);
    if (state.currentUser?.role != DemoRole.driver ||
        state.currentUser!.isDemoAccount ||
        !state.driverTrip.isOnline ||
        state.driverTrip.status == DriverTripStatus.completed) {
      return null;
    }
    return ref.read(liveRideRepositoryProvider);
  }

  void _syncDashboardGps() {
    final user = ref.read(demoStateProvider).currentUser;
    final local =
        _gpsForeground &&
        user?.role == DemoRole.driver &&
        user?.isDemoAccount == false &&
        _dashboardPublisher == null;
    if (!local || _offlineOwner?.email != user?.email) {
      _gpsTimer?.cancel();
      _gpsTimer = null;
      _offlineOwner = null;
      _offlineFix = null;
      _offlineError = null;
      _locating = false;
    }
    if (!local || _gpsTimer != null) return;
    _offlineOwner = user;
    _gpsTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _locateDriver(automatic: true),
    );
    unawaited(_locateDriver(automatic: true));
  }

  Future<void> _locateDriver({bool automatic = false}) async {
    if (!mounted || !_gpsForeground || _locating) return;
    final publisher = _dashboardPublisher;
    if (publisher != null) {
      await publisher.refreshDriverGps();
      return;
    }
    final timer = _gpsTimer;
    if (timer == null) return;
    bool current() => mounted && identical(timer, _gpsTimer);
    final rides = ref.read(liveRideRepositoryProvider);
    setState(() => _locating = true);
    try {
      final location = ref.read(locationRepositoryProvider);
      final fix =
          await (rides?.readDriverFix(automatic: automatic) ??
              (automatic
                  ? location.automaticFix()
                  : location.currentLocation()));
      if (current()) {
        setState(() {
          _offlineFix = fix;
          _offlineError = null;
        });
      }
    } on LocationFailure catch (failure) {
      if (current()) {
        setState(() {
          _offlineFix = null;
          _offlineError = failure;
        });
      }
    } finally {
      if (current()) setState(() => _locating = false);
    }
  }

  void _handleLiveDriverState() {
    if (!mounted) return;
    final state = ref.read(demoStateProvider);
    if (state.driverTrip.status == DriverTripStatus.incoming) {
      final trip = ref.read(liveRideRepositoryProvider)?.activeTrip;
      final key = (trip?['id'], trip?['accept_by']);
      if (_offerKey != key) {
        _offerKey = key;
        _startCountdown();
      }
    } else {
      _countdownTimer?.cancel();
      _countdownTimer = null;
      _offerKey = null;
    }
    final now = ref.read(rideNowProvider);
    bool awaitingCompletion() =>
        state.driverTrip.status == DriverTripStatus.inProgress &&
        (state.completionAvailableAt?.isAfter(now() ?? DateTime.now()) ??
            false);
    if (!awaitingCompletion()) {
      _completionTicker?.cancel();
      _completionTicker = null;
    } else {
      _completionTicker ??= Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || !awaitingCompletion()) {
          timer.cancel();
          _completionTicker = null;
        }
        if (mounted) setState(() {});
      });
    }
    setState(() {});
  }

  void _scheduleRequest() {
    _requestRun?.cancel();
    if (ref.read(liveRideRepositoryProvider) != null) return;
    final state = ref.read(demoStateProvider);
    if (state.driverTrip.status != DriverTripStatus.available) return;
    _requestRun = ref
        .read(demoSimulationServiceProvider)
        .scheduleDriverRequest(
          state: state,
          onRequestReceived: () {
            if (!mounted) return;
            _startCountdown();
            setState(() {});
          },
        );
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    final liveRides = ref.read(liveRideRepositoryProvider);
    final trip = liveRides?.activeTrip;
    final tripId = trip?['id'] as String?;
    final seen = tripId == null ? null : liveRides?.offerSeenAt(tripId);
    final serverNow = ref.read(rideNowProvider);
    int secondsLeft() => offerSecondsLeft(
      acceptBy: trip?['accept_by'] as String?,
      assignedAt: trip?['updated_at'] as String?,
      seenAt: seen,
      now: DateTime.now(),
      serverNow: serverNow(),
    );
    _secondsRemaining = secondsLeft();
    var nextExpiryCheck = 3;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      // Android can suspend timer callbacks while another app is foreground.
      final remaining = (30 - timer.tick).clamp(0, secondsLeft());
      if (_secondsRemaining != remaining) {
        setState(() => _secondsRemaining = remaining);
      }
      if (remaining > 0) return;
      final state = ref.read(demoStateProvider);
      if (state.driverTrip.status != DriverTripStatus.incoming) return;
      if (liveRides == null) {
        timer.cancel();
        _countdownTimer = null;
        state.driverTrip.declineRequest();
        state.driverChanged();
      } else if (!_actionPending && timer.tick >= nextExpiryCheck) {
        nextExpiryCheck = timer.tick + 3;
        unawaited(_expireRequest());
      }
    });
  }

  Future<void> _expireRequest() async {
    if (_expirePending) return;
    _expirePending = true;
    try {
      await ref.read(liveRideRepositoryProvider)?.expireRide();
    } on Exception {
      // A client timer can reach zero before the server's deadline. Retry.
    } finally {
      _expirePending = false;
    }
  }

  Future<void> _respondToOffer({required bool accept}) async {
    if (_actionPending) return;
    setState(() => _actionPending = true);
    _requestRun?.cancel();
    final state = ref.read(demoStateProvider);
    final liveRides = ref.read(liveRideRepositoryProvider);
    try {
      // Keep the live timer running through signal loss. Only a change of
      // offer or trip status should stop it.
      if (liveRides != null) {
        await (accept ? liveRides.acceptRide() : liveRides.declineRide());
        return;
      }
      _countdownTimer?.cancel();
      _countdownTimer = null;
      if (accept) {
        state.driverTrip.acceptRequest();
        ref
            .read(chatRepositoryProvider)
            .ensureActiveTripThread(
              commuterName: 'Joshua Adia',
              driverName: state.currentUser?.displayName ?? 'Driver',
              bodyNumber: '024',
              todaName: 'Calamba TODA',
            );
      } else {
        state.driverTrip.declineRequest();
      }
      state.driverChanged();
    } on Exception {
      _showLiveActionError(
        accept
            ? 'Could not accept this ride. It may have expired.'
            : 'Could not decline this request. Try again.',
      );
    } finally {
      if (mounted) setState(() => _actionPending = false);
    }
  }

  final _pendingActionErrors = <String>{};

  void _showLiveActionError(String message) {
    if (!mounted || !_pendingActionErrors.add(message)) return;
    // Never clear the whole queue to remove a repeat: a safety notice may be
    // waiting behind it.
    final notice = ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    notice.closed.then((_) => _pendingActionErrors.remove(message));
  }

  Future<void> _toggleAvailability() async {
    if (_actionPending) return;
    _actionPending = true;
    final state = ref.read(demoStateProvider);
    final liveRides = ref.read(liveRideRepositoryProvider);
    try {
      if (liveRides != null) {
        await liveRides.setDriverOnline(!state.driverTrip.isOnline);
      } else if (state.driverTrip.isOnline) {
        _requestRun?.cancel();
        state.driverTrip.goOffline();
        state.driverChanged();
      } else {
        if (state.driverTrip.status == DriverTripStatus.declined) {
          state.driverTrip.goOffline();
        }
        state.driverTrip.goOnline();
        _scheduleRequest();
        state.driverChanged();
      }
    } on Exception {
      _showLiveActionError(
        'Could not change availability. Check driver approval, GPS, and '
        'connection.',
      );
    } finally {
      _actionPending = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _advancePickup() async {
    final state = ref.read(demoStateProvider);
    final liveRides = ref.read(liveRideRepositoryProvider);
    try {
      if (liveRides == null) {
        if (state.driverTrip.status == DriverTripStatus.accepted) {
          state.driverTrip.markArrivedAtPickup();
        } else {
          state.driverTrip.startTrip();
        }
        state.driverChanged();
      } else if (state.driverTrip.status == DriverTripStatus.accepted) {
        await liveRides.markArrived();
      } else {
        await liveRides.startTrip();
      }
    } on Exception {
      _showLiveActionError('Could not update the trip. Please try again.');
    }
  }

  /// Driver-side cancel while heading to or waiting at the pickup. A last
  /// resort: the owner's rule is that a driver who does not want a ride
  /// declines it rather than accepting it, and a cancellation after
  /// accepting is reported to TODA/LGU administrators and may be penalised.
  /// The server requires a reason and records it for their review.
  Future<void> _cancelPickup() async {
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides == null) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => const _DriverCancelDialog(),
    );
    if (reason == null || !mounted) return;
    try {
      await liveRides.cancelRideAsDriver(reason);
      ref.read(chatRepositoryProvider).closeActiveTripThread();
    } on Exception {
      _showLiveActionError('Could not cancel the ride. Please try again.');
    }
  }

  Future<void> _finishTrip() async {
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides == null) {
      ref.read(demoStateProvider).finishDriverTrip();
      return;
    }
    try {
      await liveRides.finishDriverTrip();
    } on Exception {
      _showLiveActionError(SupabaseRideRepository.driverOfflineNotice);
    }
  }

  Future<void>? _reportFlow;

  Future<void> _recordSos() => _reportFlow ??=
      showTripSafetyReport(context, ref, driver: true).whenComplete(() {
        _reportFlow = null;
      });

  Future<void> _completeTrip() async {
    final state = ref.read(demoStateProvider);
    final trip = state.liveTripId;
    final liveRides = ref.read(liveRideRepositoryProvider);
    try {
      if (liveRides == null) {
        state.driverTrip.completeTrip();
        state.driverChanged();
      } else {
        await liveRides.completeTrip();
      }
      if (!mounted || state.liveTripId != trip) return;
      ref.read(chatRepositoryProvider).closeActiveTripThread();
      // Completion can come back while the driver is filing an SOS.
      final report = _reportFlow;
      if (report != null) await report;
      if (mounted && state.liveTripId == trip) context.go('/driver/rating');
    } on Exception {
      _showLiveActionError('Could not complete the trip. Please try again.');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gpsTimer?.cancel();
    _removeLiveStateListener?.call();
    _removeDashboardListeners?.call();
    _requestScreenAwake(false);
    _countdownTimer?.cancel();
    _completionTicker?.cancel();
    _requestRun?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(demoStateProvider);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            if (state.driverTrip.status == DriverTripStatus.accepted ||
                state.driverTrip.status == DriverTripStatus.arrivedAtPickup) {
              return _PickupModeCard(
                mapController: _mapController,
                arrived:
                    state.driverTrip.status == DriverTripStatus.arrivedAtPickup,
                onAction: _advancePickup,
                // Live trips only: a demo trip has no server ride to cancel.
                onCancel: ref.read(liveRideRepositoryProvider) == null
                    ? null
                    : _cancelPickup,
              );
            }
            if (state.driverTrip.status == DriverTripStatus.inProgress) {
              return _DriverTripModeCard(
                mapController: _mapController,
                onComplete: _completeTrip,
                onSos: _recordSos,
              );
            }
            final publisher = _dashboardPublisher;
            final sample = publisher == null
                ? (fix: _offlineFix, error: _offlineError)
                : publisher.publishedGps;
            final fix = sample?.fix;
            final coarse = fix?.isCoarse ?? false;
            final dashboardFix = coarse ? null : fix;
            final locationError = coarse
                ? const LocationFailure(
                    LocationFailureReason.unavailable,
                    'GPS is approximate. Enable precise location and try again.',
                  )
                : sample?.error;
            // Read fresh on every rebuild of this ListenableBuilder, same
            // reasoning as the commuter home screen's identical read: there
            // is no server-pushed invalidation for a local Hive cache, so
            // "how stale can the dot be" is bounded by how often this
            // screen already rebuilds.
            final heartbeatStale =
                ref.read(liveRideRepositoryProvider)?.heartbeatStale ?? false;
            final hasUnreadNotifications = ref
                .read(notificationsRepositoryProvider)
                .history()
                .any((item) => !item.read);
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                // Prototype driver header: who you are, which body number and
                // TODA you drive under. The bell reads the same real
                // PushNotificationService history the commuter side does
                // (device-local, not per-role) -- it used to be a hardcoded
                // "No new notices" snackbar
                // driver-side audit entry.
                Row(
                  children: [
                    Semantics(
                      button: true,
                      label: 'Profile',
                      child: InkWell(
                        onTap: () => context.push('/driver/profile'),
                        borderRadius: BorderRadius.circular(24),
                        child: RatedAvatar.own(
                          avatar: ArangAvatar(
                            name: state.currentUser?.displayName ?? 'Driver',
                            background: AppColors.primary,
                            foreground: AppColors.onPrimary,
                            imageUrl: state.currentUser?.avatarUrl,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hello, ${(state.currentUser?.displayName ?? 'Driver').split(' ').first}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                          Text(
                            state.driverTodaName == null
                                ? 'Driver account'
                                : 'Driver · ${state.driverTodaName}',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ArangIconButton(
                      icon: Icons.notifications_outlined,
                      tooltip: 'Notifications',
                      showDot: hasUnreadNotifications,
                      onPressed: () => context.push('/notifications'),
                    ),
                  ],
                ),
                if (state.driverTrip.status != DriverTripStatus.incoming)
                  const AfterTripSos(driver: true, home: true),
                const DriverDocumentsCard(),
                _AvailabilityCard(
                  status: state.driverTrip.status,
                  heartbeatStale: heartbeatStale,
                  canToggle:
                      !_actionPending &&
                      (state.driverTrip.status == DriverTripStatus.available ||
                          state.driverTrip.status == DriverTripStatus.offline ||
                          state.driverTrip.status == DriverTripStatus.declined),
                  onToggle: _toggleAvailability,
                ),
                const SizedBox(height: AppSpacing.xs),
                if (state.driverTrip.status == DriverTripStatus.available)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Row(
                      children: [
                        Icon(
                          heartbeatStale ? Icons.sync_problem : Icons.radar,
                          color: heartbeatStale
                              ? AppColors.textSecondary
                              : AppColors.primary,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            heartbeatStale
                                ? 'Reconnecting. You will not get requests '
                                      'until GPS and connection return.'
                                : 'Ready for requests. Keep the app open while you wait.',
                            style: AppTypography.bodySm,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (state.driverTrip.status == DriverTripStatus.incoming)
                  _IncomingRequestCard(
                    driverPosition:
                        state.liveDriverLocation ?? dashboardFix?.coordinate,
                    secondsRemaining: _secondsRemaining,
                    onAccept: _actionPending
                        ? null
                        : () => _respondToOffer(accept: true),
                    onDecline: _actionPending
                        ? null
                        : () => _respondToOffer(accept: false),
                  ),
                // `completed` is a brief transitional state -- completing a
                // trip now pushes straight to /driver/rating -- but a driver
                // can still land here by backing out of that screen before
                // finishing, so it keeps a real exit and the same layout
                // position as `incoming` rather than a cramped afterthought
                // below the map.
                if (state.driverTrip.status == DriverTripStatus.completed)
                  _TripCompletedCard(
                    // A driver who rates the passenger and then backs out of
                    // /driver/rating before tapping its separate "Done"
                    // button (the only thing that calls finishDriverTrip())
                    // lands back here with status still `completed` --
                    // that recovery path is intentional (see the comment
                    // above this card). What was not intentional: this
                    // button always read "Rate Passenger" regardless of
                    // driverTripRating, so a driver who HAD already rated
                    // was invited straight back into a rating screen that
                    // could only show them their own already-submitted
                    // rating, with no way out except the same easy-to-miss
                    // "Done" button -- a genuine stuck loop. Once rated,
                    // this offers the one action that actually escapes
                    // `completed`, instead of re-opening rating.
                    alreadyRated: state.driverTripRating != null,
                    onRate: () => context.push('/driver/rating'),
                    onFinish: _finishTrip,
                  ),
                // Same row treatment as the commuter dashboard's shortcuts.
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: ArangRowIcon(
                    Icons.payments_outlined,
                    background: AppColors.primaryFill,
                    foreground: AppColors.primary,
                  ),
                  title: Text(
                    'Earnings & settlements',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  subtitle: Text(
                    'Review your trip earnings',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: AppColors.textSecondary,
                  ),
                  onTap: () => context.push('/driver/earnings'),
                ),
                const SizedBox(height: AppSpacing.md),
                OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.start,
                  spacing: AppSpacing.xs,
                  overflowSpacing: AppSpacing.xxs,
                  children: [
                    Text(
                      'Your location',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    ArangBadge(
                      dashboardFix != null
                          ? 'Live GPS'
                          : locationError == null
                          ? 'No fix yet'
                          : 'GPS unavailable',
                      tone: dashboardFix == null
                          ? ArangBadgeTone.neutral
                          : ArangBadgeTone.brand,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (dashboardFix != null)
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      border: Border.all(color: AppColors.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: LiveMapView(
                      center: dashboardFix.coordinate,
                      height: 180,
                      zoom: 14.5,
                      showUserLocation: true,
                      interactive: true,
                      markers: [
                        MapMarker(
                          coordinate: dashboardFix.coordinate,
                          color: AppColors.primary,
                          radius: 8,
                        ),
                      ],
                    ),
                  )
                else if (locationError == null)
                  const SizedBox(
                    height: 180,
                    child: Center(child: Text('Waiting for device GPS…')),
                  ),
                if (locationError != null)
                  _LocationUnavailableCard(
                    message: locationError.message,
                    onRetry: _locating ? null : _locateDriver,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Once GPS reports a problem, show the reason and its remedy together
/// rather than reserving a second, empty map.
class _LocationUnavailableCard extends StatelessWidget {
  const _LocationUnavailableCard({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      border: Border.all(color: AppColors.border),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.location_off_outlined,
                size: 20,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(child: Text(message)),
            ],
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ],
      ),
    ),
  );
}

class _TripCompletedCard extends StatelessWidget {
  const _TripCompletedCard({
    required this.alreadyRated,
    required this.onRate,
    required this.onFinish,
  });

  final bool alreadyRated;
  final VoidCallback onRate;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      child: Column(
        children: [
          Icon(Icons.check_circle, color: AppColors.green, size: 42),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Trip completed',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            alreadyRated
                ? 'Your rating was submitted. Finish to go back online.'
                : 'Rate your passenger to finish and go back online.',
            textAlign: TextAlign.center,
            style: AppTypography.caption,
          ),
          const SizedBox(height: AppSpacing.sm),
          ArangButton(
            label: alreadyRated ? 'Finish' : 'Rate Passenger',
            onPressed: alreadyRated ? onFinish : onRate,
          ),
        ],
      ),
    );
  }
}

class _IncomingRequestCard extends ConsumerWidget {
  const _IncomingRequestCard({
    required this.driverPosition,
    required this.secondsRemaining,
    required this.onAccept,
    required this.onDecline,
  });

  final GeoCoordinate? driverPosition;
  final int secondsRemaining;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(demoStateProvider);
    final liveRides = ref.read(liveRideRepositoryProvider);
    final trip = liveRides?.activeTrip;
    final destination = state.destination;
    final tripMeters = destination == null
        ? null
        : haversineDistanceMeters(
            state.pickup.coordinate,
            destination.coordinate,
          );
    final pickupMeters = driverPosition == null
        ? null
        : haversineDistanceMeters(driverPosition!, state.pickup.coordinate);
    // A commuter on build 4059 or older never sends the count, so the trip
    // says 1 whatever the party. Only a larger number is worth showing.
    final passengers = liveRides == null
        ? state.passengerCount
        : (trip?['passenger_count'] as num?)?.toInt() ?? 1;
    // A local walkthrough has no server fare; it quotes the matrix itself.
    final localQuote = liveRides == null && tripMeters != null
        ? ref
              .read(fareRepositoryProvider)
              .quote(
                distanceMeters: tripMeters,
                rideType: RideType.special,
                passengerCount: passengers.clamp(1, 4),
                discountClass: DiscountClass.full,
              )
        : null;
    final fare = liveRides == null
        ? (localQuote == null ? null : localQuote.partyTotalCentavos / 100)
        : trip?['fare_estimate'] as num?;
    final systemFee = liveRides == null
        ? (localQuote?.systemFeeCentavos ?? 0) / 100
        : (trip?['system_fee'] as num?) ?? 0;
    // What the ordinance fare includes for this driver's way to the pickup.
    // Under the app fare the pickup allowance is folded into the split shown
    // below, so the raw ordinance charge would mislead.
    final pickupCharge = systemFee > 0
        ? 0
        : (((trip?['pickup_fare'] as num?) ?? 0) * 100).round();
    // The server gives a driver at most 30 s to answer an offer.
    const window = 30;
    final urgent = secondsRemaining <= 10;
    final timeColor = urgent ? AppColors.danger : AppColors.primary;
    final largeText = MediaQuery.textScalerOf(context).scale(15) > 21;
    final fareLabel = Text(
      fare == null
          ? 'Fare unavailable'
          : formatCentavos(((fare - systemFee) * 100).round()),
      style: fare == null
          ? AppTypography.caption
          : AppTypography.displaySm.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
    );
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('New ride request', style: AppTypography.h2),
              ),
              Text(
                '${secondsRemaining}s',
                style: AppTypography.label.copyWith(
                  color: timeColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          // A draining bar reads faster than a number while driving.
          Semantics(
            label: 'Respond within $secondsRemaining seconds',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: (secondsRemaining / window).clamp(0.0, 1.0),
                minHeight: 6,
                color: timeColor,
                backgroundColor: AppColors.primaryFill,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Photo and rating before the driver decides. A walkthrough
              // without a server trip has no rating to show.
              RatedAvatar(
                key: const Key('incoming-request-avatar'),
                tripId: trip?['id'] as String?,
                avatar: ArangAvatar(
                  name: state.liveCommuterName ?? 'Passenger',
                  size: 40,
                  background: AppColors.primaryFill,
                  foreground: AppColors.primaryText,
                  imageUrl: state.liveCounterpartAvatarUrl,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.liveCommuterName ?? 'Passenger',
                      maxLines: largeText ? null : 1,
                      overflow: largeText
                          ? TextOverflow.clip
                          : TextOverflow.ellipsis,
                      style: AppTypography.body.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      [
                        'Espesyal na Byahe · cash',
                        if (passengers > 1) '$passengers passengers',
                        if (pickupCharge > 0)
                          'includes ${formatCentavos(pickupCharge)} pickup charge',
                      ].join(' · '),
                      style: AppTypography.caption,
                    ),
                  ],
                ),
              ),
              if (!largeText) fareLabel,
            ],
          ),
          if (largeText) ...[
            const SizedBox(height: AppSpacing.xs),
            Align(alignment: Alignment.centerRight, child: fareLabel),
          ],
          if (systemFee > 0 && fare != null)
            Text(
              'Your fare share · collect ${formatCentavos((fare * 100).round())} cash, including ${formatCentavos((systemFee * 100).round())} system fee.',
              style: AppTypography.caption,
            ),
          const SizedBox(height: AppSpacing.md),
          ArangRouteStop(
            destination: false,
            label: pickupMeters == null
                ? 'Pickup'
                : 'Pickup · ${_distanceLabel(pickupMeters)} from you',
            name: state.pickup.name,
          ),
          const SizedBox(height: AppSpacing.sm),
          ArangRouteStop(
            destination: true,
            label: tripMeters == null
                ? 'Destination'
                : 'Destination · ${_distanceLabel(tripMeters)} trip',
            name: destination?.name ?? 'Destination',
          ),
          if (liveRides != null &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Accepting shares your location with the passenger until this ride ends. '
              'With the trip GPS notification on, sharing can continue after '
              'you lock the screen or swipe the app away.',
              style: AppTypography.caption,
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.dangerDark,
                    side: BorderSide(color: AppColors.dangerBorder),
                  ),
                  onPressed: onDecline,
                  child: const Text('Decline'),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: FilledButton(
                  onPressed: onAccept,
                  child: const Text('Accept'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Warns that cancelling is reported and may be penalised, and makes the
/// driver pick a reason before Cancel ride is enabled. Pops the reason key.
class _DriverCancelDialog extends StatefulWidget {
  const _DriverCancelDialog();

  @override
  State<_DriverCancelDialog> createState() => _DriverCancelDialogState();
}

class _DriverCancelDialogState extends State<_DriverCancelDialog> {
  String? _reason;

  @override
  Widget build(BuildContext context) {
    return ArangDialog(
      title: 'Cancel this ride?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Cancelling after accepting is reported to your TODA and LGU '
            'administrators and may lead to penalties. If you do not want a '
            'ride, decline it instead of accepting.',
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('Why are you cancelling?', style: AppTypography.label),
          const SizedBox(height: AppSpacing.xxs),
          for (final MapEntry(key: key, value: label)
              in SupabaseRideRepository.driverCancelReasons.entries)
            InkWell(
              onTap: () => setState(() => _reason = key),
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Row(
                  children: [
                    Icon(
                      _reason == key
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 20,
                      color: _reason == key
                          ? AppColors.primary
                          : AppColors.textMuted,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(child: Text(label)),
                  ],
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep ride'),
        ),
        FilledButton(
          onPressed: _reason == null
              ? null
              : () => Navigator.pop(context, _reason),
          child: const Text('Cancel ride'),
        ),
      ],
    );
  }
}

class _PickupModeCard extends ConsumerWidget {
  const _PickupModeCard({
    required this.mapController,
    required this.arrived,
    required this.onAction,
    this.onCancel,
  });

  final VoidCallback? onCancel;

  final LiveMapViewController mapController;
  final bool arrived;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(demoStateProvider);
    final live = ref.watch(liveRideRepositoryProvider) != null;
    final distance = state.liveDriverLocation == null
        ? null
        : haversineDistanceMeters(
            state.liveDriverLocation!,
            state.pickup.coordinate,
          );
    final near =
        distance != null &&
        distance <= SupabaseRideRepository.tripStepRadiusMeters;
    final canArrive = arrived || !live || state.riderConfirmedPickup || near;
    final hint = arrived || !live
        ? null
        : state.riderConfirmedPickup
        ? 'Your passenger confirmed you are here.'
        : distance == null
        ? 'Waiting for GPS to check your distance to the pickup.'
        : near
        ? null
        : '${_distanceLabel(distance)} from the pickup. You can mark arrival '
              'within 100 m, or once your passenger taps “My driver is here”.';
    return Stack(
      children: [
        Positioned.fill(
          child: state.liveDriverLocation == null
              ? const _DriverMapStatus('Waiting for device GPS…')
              : RoutePreviewMap(
                  controller: mapController,
                  from: state.liveDriverLocation!,
                  to: state.pickup.coordinate,
                  originMoves: true,
                  height: double.infinity,
                  borderRadius: BorderRadius.zero,
                  showCaption: false,
                  fallbackTop: 0,
                  interactive: true,
                ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: _DriverMapSheet(
            key: mapController.panelKey,
            stage: arrived
                ? DriverTripStatus.arrivedAtPickup
                : DriverTripStatus.accepted,
            foregroundOnly: state.driverGpsForegroundOnly,
            onCenterRoute: state.liveDriverLocation == null
                ? null
                : () => mapController.fitRoute(),
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ArangBadge(
                  arrived ? 'Waiting at pickup' : 'Navigate to pickup',
                  tone: ArangBadgeTone.green,
                ),
                const SizedBox(height: AppSpacing.sm),
                _PassengerRow(
                  name: state.liveCommuterName ?? 'Passenger',
                  detail: '${state.pickup.name} · Cash',
                  imageUrl: state.liveCounterpartAvatarUrl,
                  tripId: state.liveTripId,
                ),
              ],
            ),
            actions: [
              if (!arrived) ...[
                ArangButton(
                  label: 'Open in Maps',
                  icon: Icons.navigation_outlined,
                  variant: ArangButtonVariant.ghost,
                  onPressed: () => openExternalNavigation(
                    state.pickup.coordinate,
                    label: state.pickup.name,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              ArangButton(
                label: arrived ? 'Start Trip' : 'Arrived at Pickup',
                onPressed: canArrive ? onAction : null,
              ),
              if (hint != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(hint, style: AppTypography.caption),
              ],
              if (onCancel != null)
                TextButton(
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.dangerDark,
                  ),
                  child: const Text('Cancel ride'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DriverTripModeCard extends ConsumerWidget {
  const _DriverTripModeCard({
    required this.mapController,
    required this.onComplete,
    required this.onSos,
  });

  final LiveMapViewController mapController;
  final VoidCallback onComplete;
  final Future<void> Function() onSos;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(demoStateProvider);
    final live = ref.watch(liveRideRepositoryProvider) != null;
    final distance =
        state.liveDriverLocation == null || state.destination == null
        ? null
        : haversineDistanceMeters(
            state.liveDriverLocation!,
            state.destination!.coordinate,
          );
    final near =
        distance != null &&
        distance <= SupabaseRideRepository.tripStepRadiusMeters;
    final canComplete = !live || state.riderRequestedStop || near;
    final deadline = state.completionAvailableAt;
    final seconds = deadline == null
        ? 0
        : SupabaseRideRepository.completionSecondsRemaining(
            deadline,
            now: ref.read(rideNowProvider)(),
          );
    final hint = !live
        ? null
        : state.riderRequestedStop
        ? 'Your passenger wants to get off early. End the trip where it is '
              'safe to stop.'
        : distance == null
        ? 'Waiting for GPS to check your distance to the drop-off.'
        : near
        ? null
        : '${_distanceLabel(distance)} from the drop-off. To end early, ask '
              'your passenger to tap “Get off early”.';
    return Stack(
      children: [
        Positioned.fill(
          child: state.destination == null
              ? const _DriverMapStatus('Trip destination unavailable')
              : RoutePreviewMap(
                  controller: mapController,
                  from: state.pickup.coordinate,
                  to: state.destination!.coordinate,
                  height: double.infinity,
                  borderRadius: BorderRadius.zero,
                  showCaption: false,
                  fallbackTop: 0,
                  interactive: true,
                  additionalMarkers: [
                    if (state.liveDriverLocation != null)
                      MapMarker(
                        coordinate: state.liveDriverLocation!,
                        color: AppColors.primaryText,
                        radius: 9,
                      ),
                  ],
                ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: _DriverMapSheet(
            key: mapController.panelKey,
            stage: DriverTripStatus.inProgress,
            foregroundOnly: state.driverGpsForegroundOnly,
            onCenterRoute: state.destination == null
                ? null
                : () => mapController.fitRoute(),
            // Keep SOS separate from the scrolling trip actions, including
            // when the driver reduces the panel to see the map.
            footer: SosHoldButton(onCompleted: onSos),
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ArangBadge('On trip', tone: ArangBadgeTone.green),
                const SizedBox(height: AppSpacing.sm),
                _PassengerRow(
                  name: state.liveCommuterName ?? 'Passenger',
                  detail: '${state.destination?.name ?? 'Destination'} · Cash',
                  imageUrl: state.liveCounterpartAvatarUrl,
                  tripId: state.liveTripId,
                ),
                if (seconds > 0) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Destination reached · passenger countdown ${seconds}s',
                    style: AppTypography.caption,
                  ),
                ],
              ],
            ),
            actions: [
              // Three labelled buttons in a row cut to "C..." on a small
              // phone at large text, so Maps moves to its own row there.
              LayoutBuilder(
                builder: (context, constraints) {
                  final chat = ArangButton(
                    label: 'Chat',
                    icon: Icons.chat_outlined,
                    variant: ArangButtonVariant.ghost,
                    onPressed: () => context.push('/chat/thread-active'),
                  );
                  final call = ArangButton(
                    label: 'Call',
                    icon: Icons.call_outlined,
                    variant: ArangButtonVariant.ghost,
                    onPressed: () => showTripCallSheet(context),
                  );
                  final maps = ArangButton(
                    label: 'Maps',
                    icon: Icons.navigation_outlined,
                    variant: ArangButtonVariant.ghost,
                    onPressed: state.destination == null
                        ? null
                        : () => openExternalNavigation(
                            state.destination!.coordinate,
                            label: state.destination!.name,
                          ),
                  );
                  final scale = MediaQuery.textScalerOf(context).scale(1);
                  final roomy =
                      constraints.maxWidth / 3 >= tripActionMinWidth * scale;
                  if (roomy) {
                    return Row(
                      children: [
                        Expanded(child: chat),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(child: call),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(child: maps),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: chat),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(child: call),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      SizedBox(width: double.infinity, child: maps),
                    ],
                  );
                },
              ),
              const SizedBox(height: AppSpacing.xs),
              ArangButton(
                label: 'Complete Trip',
                onPressed: canComplete ? onComplete : null,
              ),
              if (hint != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(hint, style: AppTypography.caption),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PassengerRow extends StatelessWidget {
  const _PassengerRow({
    required this.name,
    required this.detail,
    this.imageUrl,
    this.tripId,
  });

  final String name;
  final String detail;
  final String? imageUrl;
  final String? tripId;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        RatedAvatar(
          tripId: tripId,
          avatar: ArangAvatar(
            name: name,
            size: 40,
            background: AppColors.primaryFill,
            foreground: AppColors.primaryText,
            imageUrl: imageUrl,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: Theme.of(context).textTheme.titleLarge),
              Text(detail, style: AppTypography.caption),
            ],
          ),
        ),
      ],
    );
  }
}

/// For missing coordinates, place the status in the same exposed part of
/// the map as the renderer's no-provider/error state.
class _DriverMapStatus extends StatelessWidget {
  const _DriverMapStatus(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: AppTypography.bodySm,
      ),
    ),
  );
}

/// Both a denied platform permission and an expired tracking lease can cause
/// this state. Do not attribute it to a particular setting without evidence.
class _ForegroundGpsNotice extends StatelessWidget {
  const _ForegroundGpsNotice({required this.compact});

  static const message = 'Keep ArangCada open. Background GPS is unavailable.';
  final bool compact;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.amberFill,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppSpacing.xs : AppSpacing.sm,
          vertical: compact ? AppSpacing.xxs : AppSpacing.xs,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!compact) ...[
              Icon(
                Icons.location_off_outlined,
                color: AppColors.amberText,
                size: 20,
              ),
              const SizedBox(width: AppSpacing.xs),
            ],
            Expanded(
              child: Text(
                compact ? 'No background GPS. Keep this app open.' : message,
                semanticsLabel: message,
                textAlign: compact ? TextAlign.center : TextAlign.start,
                style: AppTypography.bodySm.copyWith(
                  height: compact ? 1.15 : null,
                  color: AppColors.amberText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DriverMapSheet extends StatefulWidget {
  const _DriverMapSheet({
    required this.stage,
    required this.header,
    required this.actions,
    required this.onCenterRoute,
    required this.foregroundOnly,
    this.footer,
    super.key,
  });

  final DriverTripStatus stage;

  /// Identity and current status appear before the trip actions.
  final Widget header;

  /// Actions stay in the same scroll position as the header, so expanding the
  /// panel reveals them without recreating their state.
  final List<Widget> actions;
  final VoidCallback? onCenterRoute;
  final bool foregroundOnly;
  final Widget? footer;

  @override
  State<_DriverMapSheet> createState() => _DriverMapSheetState();
}

class _DriverMapSheetState extends State<_DriverMapSheet> {
  final _bodyKey = GlobalKey();
  double? _bodyHeight;
  bool _measurePending = false;

  // Size each resting trip sheet to its actual rendered content. Do not
  // duplicate text layout or guess heights for optional actions/long names.
  // Measuring after layout never interferes with the user's scroll position.
  void _scheduleMeasure() {
    if (_measurePending) return;
    _measurePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurePending = false;
      if (!mounted) return;
      final size = _bodyKey.currentContext?.size;
      if (size == null ||
          (_bodyHeight != null && (_bodyHeight! - size.height).abs() <= .5)) {
        return;
      }
      setState(() => _bodyHeight = size.height);
    });
  }

  // Keep a readable strip of map above the *entire* overlay, including
  // multi-line attribution, large text, a GPS warning, and the actual SOS
  // footer. Users may still expand the sheet to intentionally cover the map.
  double _restingExtent(
    BuildContext context,
    double room,
    double minimum,
    double safe,
  ) {
    final scaler = MediaQuery.textScalerOf(context);
    final preferred =
        MediaQuery.sizeOf(context).height < 720 && scaler.scale(1) > 1.15
        ? .8
        : .66;
    if (room <= 0) return preferred.clamp(minimum + .02, .94);
    // The retry icon and a single line of map status share a 48dp row.
    // Missing route inputs can wrap onto two lines instead.
    final visibleStrip = widget.onCenterRoute != null
        ? (scaler.scale(20) + AppSpacing.xl).clamp(68.0, double.infinity)
        : (2 * scaler.scale(20) + AppSpacing.md).clamp(64.0, double.infinity);
    final maxRest = (1 - visibleStrip / room).clamp(.30, preferred);
    // The pinned SOS footer already has its own space outside this sheet.
    final height = _bodyHeight;
    final contentRest = height == null
        ? maxRest
        : (height + AppSizes.minTapTarget + safe) / room;
    return contentRest.clamp(0.0, maxRest).clamp(minimum + .02, .94);
  }

  @override
  Widget build(BuildContext context) {
    final footer = widget.footer;
    // The driver tab bar takes another 62 dp above the gesture inset.
    // Preserve the emergency actions, readable warning and map retry area.
    final compact =
        MediaQuery.sizeOf(context).height < 680 &&
        MediaQuery.textScalerOf(context).scale(14) > 20;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The map credit sits on the map, just above the sheet, so a tall
        // sheet on a small phone at large text can't scroll it out of view.
        if (widget.onCenterRoute != null && LiveMapView.hasRenderer)
          ColoredBox(
            // When expanded the credit can cover the map failure message.
            // Avoid showing either that text or half a Retry underneath it.
            color: AppColors.surface,
            child: Padding(
              padding: EdgeInsets.only(
                left: compact ? 4 : 12,
                right: compact ? 4 : 20,
                bottom: compact ? AppSpacing.xxs : AppSpacing.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: _VisibleMapAttribution(compact: compact),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  SizedBox.square(
                    dimension: AppSizes.minTapTarget,
                    child: ArangIconButton(
                      icon: Icons.center_focus_strong,
                      tooltip: 'Center route',
                      onPressed: widget.onCenterRoute,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (widget.foregroundOnly)
          Padding(
            padding: EdgeInsets.only(
              left: compact ? AppSpacing.xxs : AppSpacing.sm,
              right: compact ? AppSpacing.xxs : AppSpacing.sm,
              bottom: compact ? AppSpacing.xxs : AppSpacing.xs,
            ),
            child: _ForegroundGpsNotice(compact: compact),
          ),
        Flexible(
          fit: FlexFit.loose,
          child: LayoutBuilder(
            builder: (context, bounds) {
              _scheduleMeasure();
              final room = bounds.maxHeight;
              // A fractional minimum alone can be shorter than the 48dp drag
              // handle once the large-text warning, credit and SOS are laid out.
              final safe = footer == null
                  ? MediaQuery.paddingOf(context).bottom
                  : 0.0;
              final minimum = room > 0
                  ? ((AppSizes.minTapTarget + safe + 4) / room).clamp(.28, .82)
                  : .28;
              return MediaQuery.removePadding(
                context: context,
                removeBottom: footer != null,
                child: ResizableSheetPanel(
                  // Pickup, arrival and the active trip have different actions.
                  // Start each new stage at its own measured resting size;
                  // do not carry an old user-snapped fraction into it.
                  key: ValueKey(widget.stage),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(AppRadii.sheet),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.shadowLight,
                        blurRadius: 10,
                        offset: Offset(0, -4),
                      ),
                    ],
                  ),
                  minimum: minimum,
                  resting: _restingExtent(context, room, minimum, safe),
                  dismissible: false,
                  tapRestToMin: true,
                  builder: (context) {
                    final body = Padding(
                      key: _bodyKey,
                      // Room under the last button, above the phone's gesture bar.
                      padding: EdgeInsets.fromLTRB(
                        20,
                        0,
                        20,
                        AppSpacing.lg + MediaQuery.paddingOf(context).bottom,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          widget.header,
                          const SizedBox(height: AppSpacing.md),
                          ...widget.actions,
                        ],
                      ),
                    );
                    return NotificationListener<SizeChangedLayoutNotification>(
                      onNotification: (_) {
                        _scheduleMeasure();
                        return false;
                      },
                      child: SizeChangedLayoutNotifier(child: body),
                    );
                  },
                ),
              );
            },
          ),
        ),
        // Reserve the real height of SOS before calculating the sheet snaps.
        // A percentage of screen height cannot guarantee this at 200% text.
        if (footer != null)
          ColoredBox(
            color: AppColors.surface,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  20,
                  AppSpacing.xs,
                  20,
                  AppSpacing.sm,
                ),
                child: footer,
              ),
            ),
          ),
      ],
    );
  }
}

class _VisibleMapAttribution extends StatelessWidget {
  const _VisibleMapAttribution({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        AppConfig.isGoogleMapsConfigured && useGoogleStack
            ? 'Routing: Google Routes API'
            : '© MapTiler © OpenStreetMap contributors · routing: openrouteservice when available',
        style: TextStyle(
          // Match the map's own credit on compact screens.
          fontSize: compact ? 9 : 10,
          height: compact ? 1.15 : null,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}

class _AvailabilityCard extends StatelessWidget {
  const _AvailabilityCard({
    required this.status,
    required this.heartbeatStale,
    required this.canToggle,
    required this.onToggle,
  });

  final DriverTripStatus status;
  final bool heartbeatStale;
  final bool canToggle;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    // The trip state machine retains the driver's online preference
    // through completion. New offers wait for the end-of-trip flow.
    final paused = status == DriverTripStatus.completed;
    final respondingToOffer = status == DriverTripStatus.incoming;
    final online = !paused && status != DriverTripStatus.offline;
    final reconnecting = status == DriverTripStatus.available && heartbeatStale;
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(
          top: AppSpacing.md,
          bottom: AppSpacing.lg,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    paused
                        ? 'Requests paused'
                        : online
                        ? "You're online"
                        : 'Ready when you are.',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    paused
                        ? 'Finish your last trip to receive new requests.'
                        : respondingToOffer
                        ? 'Respond to this request before changing availability.'
                        : reconnecting
                        ? 'Waiting for GPS and a connection.'
                        : online
                        ? 'You can receive ride requests.'
                        : 'Go online to receive ride requests.',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            // Going online is this screen's main action, so the switch is
            // drawn larger and states its current mode in words.
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  label: paused
                      ? 'Availability locked until you finish your trip'
                      : respondingToOffer
                      ? 'Availability locked during this request'
                      : online
                      ? 'Go offline'
                      : 'Go online',
                  child: Transform.scale(
                    scale: 1.2,
                    child: Switch(
                      value: online,
                      onChanged: canToggle ? (_) => onToggle() : null,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                ExcludeSemantics(
                  child: Text(
                    paused
                        ? 'Paused'
                        : online
                        ? 'Online'
                        : 'Offline',
                    style: AppTypography.label.copyWith(
                      color: online ? AppColors.primary : AppColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _distanceLabel(double meters) => meters < 1000
    ? '${meters.round()} m'
    : '${(meters / 1000).toStringAsFixed(1)} km';
