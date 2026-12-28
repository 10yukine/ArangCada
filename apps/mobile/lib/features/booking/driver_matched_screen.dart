import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/widgets/rated_avatar.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../core/format/distance_format.dart';
import '../../core/format/money_format.dart';
import '../../core/widgets/arang_dialog.dart';
import '../../core/widgets/arang_ui.dart';
import '../../core/widgets/drag_sheet_scaffold.dart';
import '../../core/widgets/empty_state_card.dart';
import '../../core/widgets/trip_call_sheet.dart';
import '../../core/widgets/trip_share_sheet.dart';
import '../../core/widgets/map/live_map_view.dart';
import '../../data/mock/demo_state.dart';
import '../../data/providers/repository_providers.dart';
import '../trip/after_trip_sos.dart';
import '../../data/remote/ride_time_client.dart';
import '../../demo/demo_simulation.dart';
import '../../domain/models/booking.dart';

/// One screen for the whole wait: matched, on the way, and arrived.
///
/// This used to be two. `DriverMatchedScreen` showed a static confirmation and
/// then navigated to `DriverApproachScreen`, which repeated the same driver
/// card with different words. A commuter saw the screen change for no reason
/// they could act on, and the app kept two copies of "who is coming and how do
/// I reach them" that could drift apart.
///
/// The map is **live driver tracking**, not a route preview. The commuter does
/// not need to see which streets the driver takes to reach them -- that is the
/// driver's problem, and drawing it invites second-guessing a route the rider
/// has no say in. What they need is "where are they now, and are they getting
/// closer". The route only becomes the commuter's business once they are in the
/// vehicle, which is `active_trip_screen`.
///
/// ## No SOS here, deliberately
///
/// The project owner ruled on this on 4 Sep 2026 and the reasoning should
/// survive: the driver has no passenger yet, so an emergency report at this
/// point creates accountability against a driver for something that cannot have
/// happened in their vehicle. Waiting alone at a terminal is not a hazard this
/// app introduced or can answer for; a commuter in danger before pickup should
/// call 911, and ArangCada should not pretend to be that channel. SOS starts
/// where the ride does.
class DriverMatchedScreen extends ConsumerStatefulWidget {
  const DriverMatchedScreen({this.now, super.key});

  final DateTime Function()? now;

  @override
  ConsumerState<DriverMatchedScreen> createState() =>
      _DriverMatchedScreenState();
}

class _DriverMatchedScreenState extends ConsumerState<DriverMatchedScreen>
    with WidgetsBindingObserver {
  /// How long a commuter may cancel without it counting against them.
  static const _cancelWindowSeconds = 60;

  bool _mapFailed = false;
  late final _mapController = LiveMapViewController(
    onStyleFailureChanged: (failed) => setState(() => _mapFailed = failed),
  );
  DemoSimulationRun? _approachRun;
  DemoSimulationRun? _arrivalRun;
  Timer? _liveTransition;
  Timer? _cancelWindowTimer;

  int _secondsRemaining = 0;
  int _cancelSecondsRemaining = _cancelWindowSeconds;
  bool _arrived = false;
  bool _cancelling = false;
  bool _confirmingDriver = false;
  DemoState? _liveState;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = ref.read(demoStateProvider);
    final liveRides = ref.read(liveRideRepositoryProvider);

    if (liveRides != null) {
      // Attached unconditionally, not only when the status currently reads
      // `approaching`. A real trip can already be past that by the time this
      // screen finishes mounting, and a listener attached conditionally would
      // never fire again -- leaving the screen permanently stale no matter what
      // the driver did next.
      _arrived = liveRides.activeTrip?['status'] == 'arrived';
      state.addListener(_handleLiveTripChange);
      _liveState = state;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleLiveTripChange();
      });

      if (state.activeBooking?.status == BookingStatus.matched) {
        _liveTransition = Timer(const Duration(milliseconds: 700), () {
          if (!mounted) return;
          if (state.activeBooking?.status == BookingStatus.matched) {
            state.activeBooking!.beginDriverApproach();
            state.bookingChanged();
          }
        });
      }
    } else {
      _startDemoRun(state);
    }

    _startCancelWindow();
  }

  /// Drives the sandbox through matched -> approaching -> arrived -> in
  /// progress. Previously split across two screens, which is why the approach
  /// simulation had to be re-scheduled after a navigation.
  void _startDemoRun(DemoState state) {
    final status = state.activeBooking?.status;
    if (status == BookingStatus.matched) {
      _approachRun = ref
          .read(demoSimulationServiceProvider)
          .scheduleDriverApproachStart(
            state: state,
            onApproachStarted: () {
              if (mounted) _scheduleArrival(state);
            },
          );
    } else if (status == BookingStatus.approaching) {
      _scheduleArrival(state);
    }
  }

  void _scheduleArrival(DemoState state) {
    _arrivalRun = ref
        .read(demoSimulationServiceProvider)
        .scheduleDriverArrival(
          state: state,
          onEtaChanged: (seconds) {
            if (mounted) setState(() => _secondsRemaining = seconds);
          },
          onArrived: () {
            if (mounted) setState(() => _arrived = true);
          },
          onTripStarted: () {
            if (mounted) context.go('/trip/active');
          },
        );
    if (mounted) {
      setState(() => _secondsRemaining = _arrivalRun!.totalSeconds);
    }
  }

  // Keep ticking after cancellation expires so a silent driver feed ages
  // without needing another event or an extra network request.
  void _startCancelWindow() {
    _cancelWindowTimer?.cancel();
    _cancelSecondsRemaining = _remainingCancellationSeconds();
    _cancelWindowTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _cancelSecondsRemaining = _remainingCancellationSeconds());
    });
  }

  int _remainingCancellationSeconds() {
    final acceptedAt = ref
        .read(demoStateProvider)
        .activeBooking
        ?.driverAcceptedAt;
    if (acceptedAt == null) return 0;
    final remaining = acceptedAt
        .add(const Duration(seconds: _cancelWindowSeconds))
        .difference(widget.now?.call() ?? DateTime.now().toUtc());
    return (remaining.inMilliseconds / 1000).ceil().clamp(
      0,
      _cancelWindowSeconds,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() => _cancelSecondsRemaining = _remainingCancellationSeconds());
    }
  }

  void _handleLiveTripChange() {
    if (!mounted) return;
    final state = ref.read(demoStateProvider);
    if (state.activeBooking == null ||
        state.activeBooking?.status == BookingStatus.cancelled) {
      _liveTransition?.cancel();
      _cancelWindowTimer?.cancel();
      return;
    }
    if (state.activeBooking?.status == BookingStatus.inProgress) {
      // Deferred a frame: this callback can itself run from a post-frame
      // callback registered in initState, and navigating from inside a
      // ChangeNotifier listener risks tearing down the tree mid-notification.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            state.activeBooking?.status == BookingStatus.inProgress) {
          context.go('/trip/active');
        }
      });
      return;
    }
    final arrived =
        ref.read(liveRideRepositoryProvider)?.activeTrip?['status'] ==
        'arrived';
    if (_arrived != arrived) setState(() => _arrived = arrived);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _liveState?.removeListener(_handleLiveTripChange);
    _approachRun?.cancel();
    _arrivalRun?.cancel();
    _liveTransition?.cancel();
    _cancelWindowTimer?.cancel();
    super.dispose();
  }

  /// Lifts the driver's 100 m arrival rule when the two meet away from the
  /// pickup pin. Only the commuter can say the driver is with them.
  Future<void> _confirmDriverHere() async {
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides == null || _confirmingDriver) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ArangDialog(
        title: 'Is your driver here?',
        content: const Text(
          'Tap Yes only if your driver is with you. They can then mark that '
          'they have arrived.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not yet'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Yes, they are here'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _confirmingDriver = true);
    try {
      await liveRides.confirmDriverHere();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not confirm. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _confirmingDriver = false);
    }
  }

  Future<void> _cancelRide() async {
    if (_cancelling) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ArangDialog(
        title: 'Cancel ride?',
        content: const Text(
          'Your driver is already heading to the pickup point. Cancel this '
          'ride request?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep Ride'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cancel Ride'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final state = ref.read(demoStateProvider);
    final status = state.activeBooking?.status;
    if (_cancelling ||
        _arrived ||
        _remainingCancellationSeconds() <= 0 ||
        (status != BookingStatus.matched &&
            status != BookingStatus.approaching)) {
      return;
    }
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides == null) {
      _approachRun?.cancel();
      _arrivalRun?.cancel();
      _cancelWindowTimer?.cancel();
      state.activeBooking = null;
      state.bookingChanged();
    } else {
      setState(() => _cancelling = true);
      try {
        await liveRides.cancelRide();
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not cancel the ride. Try again.'),
            ),
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _cancelling = false);
      }
    }
    if (mounted) context.go('/home');
  }

  ({String label, bool stale}) _pickupStatus(DemoState state, bool live) {
    if (_arrived) return (label: 'Arrived', stale: false);
    if (state.forceEtaFallback) return (label: 'Updating', stale: true);
    if (!live) return (label: '$_secondsRemaining sec', stale: false);
    final serverNow = ref.read(rideNowProvider)();
    final age = state.driverLocationDisplayAge(serverNow);
    if (state.liveDriverLocation == null) {
      return (label: 'Waiting for GPS', stale: true);
    }
    // A just-delivered row may contain yesterday's position. Without a
    // trusted fix time we can say when a distinct snapshot was received,
    // never that the physical GPS is live.
    if (age == null ||
        (serverNow == null && age <= const Duration(seconds: 15))) {
      return (label: 'Last known GPS', stale: true);
    }
    if (age <= const Duration(seconds: 15)) {
      return (label: 'Live GPS', stale: false);
    }
    final elapsed = age.inMinutes == 0
        ? '${age.inSeconds}s ago'
        : '${age.inMinutes} min ago';
    return (
      label: serverNow == null ? 'Received $elapsed' : 'GPS $elapsed',
      stale: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(demoStateProvider);
    return Scaffold(
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final booking = state.activeBooking;
          final waiting =
              booking != null &&
              (booking.status == BookingStatus.matched ||
                  booking.status == BookingStatus.approaching);
          if (!waiting) {
            final cancelled = booking?.status == BookingStatus.cancelled;
            // A driver can now cancel during pickup (e.g. a no-show). Say
            // so plainly and offer the obvious next step: book again.
            final driverCancelled =
                ref.read(liveRideRepositoryProvider)?.activeTrip?['status'] ==
                'cancelled_by_driver';
            // Centred: a lone card at the top of a blank screen read as
            // unfinished on the live test.
            return SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      driverCancelled
                          ? EmptyStateCard(
                              icon: Icons.cancel_outlined,
                              title: 'Your driver cancelled',
                              message:
                                  'Nothing was charged. You can book another ride now.',
                              actionLabel: 'Book another ride',
                              onAction: () => context.go('/home'),
                            )
                          : EmptyStateCard(
                              icon: cancelled
                                  ? Icons.cancel_outlined
                                  : Icons.route,
                              title: cancelled
                                  ? 'Ride cancelled'
                                  : 'No driver on the way',
                              message: 'Open Trips to check your latest ride.',
                              actionLabel: 'View trips',
                              onAction: () => context.go('/trips'),
                            ),
                      if (cancelled || driverCancelled)
                        const AfterTripSos(driver: false),
                    ],
                  ),
                ),
              ),
            );
          }

          // Never an invented person: unknown details stay generic.
          final driverName = state.liveDriverName ?? 'Your driver';
          final toda = state.liveTodaName;
          final live = ref.read(liveRideRepositoryProvider) != null;
          final status = _pickupStatus(state, live);
          final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
          // At 200% the confirmation and cancellation labels need extra lines.
          final extraHeight = 200 * (textScale - 1.5).clamp(0.0, 0.5);
          final compactActions = textScale > 1.3;
          final mapTop = MediaQuery.paddingOf(context).top;
          final hasMap = LiveMapView.hasRenderer && !_mapFailed;
          final collapsedHeight = min(
            360 + extraHeight + MediaQuery.paddingOf(context).bottom,
            MediaQuery.sizeOf(context).height - mapTop - (hasMap ? 128 : 64),
          );
          // When the map needs room for its credit, retain the complete
          // pickup and fare in expanded details instead of clipping a line.
          final compactPeek =
              textScale > 1.5 &&
              collapsedHeight - MediaQuery.paddingOf(context).bottom < 410;
          final cancellable = !_arrived && _cancelSecondsRemaining > 0;

          return DragSheetScaffold(
            collapsedHeight: collapsedHeight,
            handleSemanticLabel: 'Driver details',
            // Center the driver on the visible map. A full-screen canvas
            // puts both the marker and attribution behind the collapsed
            // sheet. Do not also apply that sheet inset in the native SDK.
            background: Padding(
              padding: EdgeInsets.only(bottom: collapsedHeight),
              child: LiveMapView(
                fallbackTop: mapTop,
                controller: _mapController,
                // Centred on the driver, not the route. Where they are now is the
                // only thing the commuter can act on while waiting.
                center: state.liveDriverLocation ?? state.pickup.coordinate,
                borderRadius: BorderRadius.zero,
                interactive: true,
                markers: [
                  // Pickup in the app's blue, like its route dot; the driver
                  // larger and darker so the two never read as one.
                  MapMarker(
                    coordinate: state.pickup.coordinate,
                    color: AppColors.primary,
                    radius: 8,
                  ),
                  if (state.liveDriverLocation != null)
                    MapMarker(
                      coordinate: state.liveDriverLocation!,
                      color: AppColors.primaryText,
                      radius: 10,
                    ),
                ],
              ),
            ),
            handleTrailing: !hasMap
                ? null
                : ArangIconButton(
                    icon: Icons.center_focus_strong,
                    tooltip: 'Center map',
                    onPressed: () => _mapController.recenter(),
                  ),
            footer: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Contact actions stay outside the clipped, draggable body.
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: compactActions ? 3 : 2,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, AppSizes.minTapTarget),
                          ),
                          label: const Text('Message'),
                          icon: compactActions
                              ? null
                              : const Icon(Icons.chat_outlined),
                          onPressed: () => context.push('/chat/thread-active'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        flex: 2,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, AppSizes.minTapTarget),
                          ),
                          label: const Text('Call'),
                          icon: compactActions
                              ? null
                              : const Icon(Icons.call_outlined),
                          onPressed: () => showTripCallSheet(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (live && !_arrived) ...[
                  OutlinedButton(
                    onPressed: state.riderConfirmedPickup || _confirmingDriver
                        ? null
                        : _confirmDriverHere,
                    child: Text(
                      state.riderConfirmedPickup
                          ? 'You confirmed your driver is here'
                          : 'My driver is here',
                      style: state.riderConfirmedPickup
                          ? AppTypography.label
                          : null,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (cancellable || _cancelling)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.screenBackground,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.dangerDark,
                      ),
                      onPressed: cancellable && !_cancelling
                          ? _cancelRide
                          : null,
                      child: Text(
                        _cancelling
                            ? 'Cancelling ride…'
                            : 'Cancel ride · '
                                  '${_cancelSecondsRemaining ~/ 60}:${(_cancelSecondsRemaining % 60).toString().padLeft(2, '0')}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.xxs,
                    ),
                    child: Text(
                      _arrived
                          ? 'Cancellation closed at pickup'
                          : 'Cancellation window has expired',
                      textAlign: TextAlign.center,
                      style: AppTypography.caption,
                    ),
                  ),
              ],
            ),
            sheetBuilder: (context, expanded) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Keep the badge and GPS together above the pinned controls.
                // A wrapped address must never push the driver out of view.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RatedAvatar(
                      tripId: state.liveTripId,
                      avatar: ArangAvatar(
                        name: driverName,
                        size: 44,
                        imageUrl: state.liveCounterpartAvatarUrl,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            driverName,
                            style: AppTypography.h2,
                            maxLines: expanded ? null : 1,
                            overflow: expanded ? null : TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: AppSpacing.xxs),
                          Text(
                            status.label,
                            style: AppTypography.label.copyWith(
                              color: status.stale
                                  ? AppColors.textMuted
                                  : AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (expanded) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(toda == null ? 'Tricycle' : 'Tricycle · $toda'),
                  const Divider(),
                  Text(
                    _arrived ? 'Meet your driver.' : 'Pickup details',
                    style: AppTypography.display,
                  ),
                ] else if (!compactPeek) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    "${_arrived ? 'Pickup' : 'Driver en route'} · ${booking.pickupName}",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodySm,
                  ),
                ],
                // The total is only known now: it includes the driver's way
                // to the pickup, which the review screen could only bound.
                if ((expanded || !compactPeek) &&
                    (booking.pickupChargeCentavos > 0 ||
                        booking.fareQuote.systemFeeCentavos > 0)) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Fare ${formatCentavos(booking.fareQuote.partyTotalCentavos)} · '
                    '${booking.fareQuote.systemFeeCentavos > 0 ? 'driver supplement ${formatCentavos(booking.fareQuote.serviceSupplementCentavos)}, system fee ${formatCentavos(booking.fareQuote.systemFeeCentavos)}' : 'includes ${formatCentavos(booking.pickupChargeCentavos)} pickup charge'}'
                    '${booking.pickupDistanceMeters == null ? '' : ', driver ${formatMeters(booking.pickupDistanceMeters!)} away'}',
                    style: AppTypography.bodySm,
                  ),
                ],
                if (expanded) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    _arrived
                        ? live
                              ? 'Once you are on board, your driver can start the trip.'
                              : 'Your driver is at the pickup point.'
                        : status.stale
                        ? 'Waiting for a new location from your driver.'
                        : 'Driver is heading to your pickup point.',
                  ),
                ],
                if (expanded && state.forceEtaFallback) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'ETA fallback · route estimate unavailable',
                    style: AppTypography.caption,
                  ),
                ],

                // Family can follow along from the moment a driver is on the
                // way. Live trips only: a demo trip has no server link.
                if (live && expanded)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => showTripShareSheet(context),
                      icon: const Icon(Icons.share_location_outlined),
                      label: const Text('Share trip'),
                    ),
                  ),

                if (expanded) ...[
                  const SizedBox(height: AppSpacing.md),
                  const Divider(),
                  const SizedBox(height: AppSpacing.sm),
                  ArangRouteStop(
                    destination: false,
                    label: 'Pickup',
                    name: booking.pickupName,
                    maxNameLines: null,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  ArangRouteStop(
                    destination: true,
                    label: 'Destination',
                    name: booking.destinationName,
                    maxNameLines: null,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
