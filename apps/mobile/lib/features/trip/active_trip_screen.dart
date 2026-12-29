import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/widgets/rated_avatar.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../app/mobile_settings.dart';
import '../../config/app_config.dart';
import '../../core/format/money_format.dart';
import '../../core/widgets/map/live_map_view.dart';
import '../../core/widgets/drag_sheet_scaffold.dart';
import '../../core/widgets/map/route_preview_map.dart';
import '../../core/widgets/arang_ui.dart';
import '../../core/widgets/empty_state_card.dart';
import '../../core/widgets/trip_call_sheet.dart';
import '../../core/widgets/trip_share_sheet.dart';
import '../../core/widgets/sos_hold_button.dart';
import 'trip_safety_report.dart';
import '../../data/providers/repository_providers.dart';
import 'after_trip_sos.dart';
import '../../data/remote/ride_time_client.dart';
import '../../data/remote/supabase_ride_repository.dart';
import '../../demo/demo_simulation.dart';
import '../../domain/models/booking.dart';
import '../../core/widgets/arang_dialog.dart';

class ActiveTripScreen extends ConsumerStatefulWidget {
  const ActiveTripScreen({super.key});

  @override
  ConsumerState<ActiveTripScreen> createState() => _ActiveTripScreenState();
}

class _ActiveTripScreenState extends ConsumerState<ActiveTripScreen> {
  bool _mapFailed = false;
  late final _mapController = LiveMapViewController(
    onStyleFailureChanged: (failed) => setState(() => _mapFailed = failed),
  );
  DemoSimulationRun? _completionRun;
  bool _completionStarted = false;
  Listenable? _liveState;
  Timer? _locationAgeTicker;

  @override
  void initState() {
    super.initState();
    _locationAgeTicker = Timer.periodic(const Duration(seconds: 5), (_) {
      final state = ref.read(demoStateProvider);
      final silence = state.driverLocationSilence;
      if (mounted &&
          state.activeBooking?.status == BookingStatus.inProgress &&
          silence != null) {
        setState(() {});
        final rides = ref.read(liveRideRepositoryProvider);
        if (rides != null && silence > const Duration(seconds: 30)) {
          unawaited(rides.checkRiderDestinationArrival());
        }
      }
    });
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides == null) {
      _scheduleCompletion();
    } else {
      _liveState = ref.read(demoStateProvider);
      _liveState!.addListener(_handleLiveTripChange);
      _handleLiveTripChange();
    }
  }

  void _scheduleCompletion() {
    _completionRun?.cancel();
    final state = ref.read(demoStateProvider);
    if (state.activeBooking?.status != BookingStatus.inProgress) return;
    _completionRun = ref
        .read(demoSimulationServiceProvider)
        .scheduleTripCompletion(
          state: state,
          onCompletionDue: _onCompletionDue,
        );
  }

  /// Reaching the destination does NOT end the ride. The commuter confirms.
  /// A 60-second countdown auto-confirms so a distracted rider -- or a demo --
  /// never stalls, and confirming early cancels it.
  void _onCompletionDue() {
    if (!mounted || _completionStarted || _awaitingConfirmation) return;
    final booking = ref.read(demoStateProvider).activeBooking;
    if (booking?.status != BookingStatus.inProgress) return;
    setState(() {
      _awaitingConfirmation = true;
      _secondsLeft = _confirmWindow.inSeconds;
    });
    _confirmTicker?.cancel();
    _confirmTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_reportOpen) return;
      setState(() => _secondsLeft -= 1);
      if (_secondsLeft <= 0) {
        timer.cancel();
        _confirmArrival();
      }
    });
  }

  void _confirmArrival() {
    if (!mounted || _completionStarted) return;
    _confirmTicker?.cancel();
    final booking = ref.read(demoStateProvider).activeBooking;
    if (booking?.status != BookingStatus.inProgress) return;
    _completionStarted = true;
    setState(() => _awaitingConfirmation = false);
    _completeTrip(booking!);
  }

  /// Three minutes, not one.
  ///
  /// This is a fallback for a distracted rider, not the normal way a ride ends
  /// -- the rider confirming is. Sixty seconds was easy to blow through: most
  /// rides are cash, and finding the fare, waiting for change and climbing out
  /// of a tricycle regularly takes longer than that, so the ride auto-finished
  /// while the rider was still sitting in it.
  static const Duration _confirmWindow = Duration(minutes: 3);
  Timer? _confirmTicker;
  DateTime? _liveDeadline;
  bool _awaitingConfirmation = false;

  int _secondsLeft = 0;

  @override
  void dispose() {
    _liveState?.removeListener(_handleLiveTripChange);
    _confirmTicker?.cancel();
    _locationAgeTicker?.cancel();
    _completionRun?.cancel();
    super.dispose();
  }

  void _handleLiveTripChange() {
    if (!mounted) return;
    final state = ref.read(demoStateProvider);
    if (state.activeBooking?.status != BookingStatus.inProgress) {
      _confirmTicker?.cancel();
    }
    if (state.activeBooking?.status == BookingStatus.completed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openRating();
      });
      return;
    }
    if (state.activeBooking?.status != BookingStatus.inProgress) return;
    if (_completionStarted) return;
    final deadline = state.completionAvailableAt;
    if (deadline == _liveDeadline) return;
    _liveDeadline = deadline;
    _confirmTicker?.cancel();
    if (deadline == null) {
      setState(() => _awaitingConfirmation = false);
      return;
    }
    final trip = state.liveTripId;
    final now = ref.read(rideNowProvider);
    int secondsLeft() =>
        SupabaseRideRepository.completionSecondsRemaining(deadline, now: now());
    setState(() {
      _awaitingConfirmation = true;
      _secondsLeft = secondsLeft();
    });
    _confirmTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (state.liveTripId != trip) {
        timer.cancel();
        setState(() => _awaitingConfirmation = false);
        return;
      }
      // A new SOS needs an active trip. Keep the server deadline, but
      // don't auto-finish underneath the report or its delivery receipt.
      final remaining = secondsLeft();
      if (remaining != _secondsLeft) setState(() => _secondsLeft = remaining);
      if (remaining <= 0 && !_reportOpen) {
        timer.cancel();
        _confirmArrival();
      }
    });
  }

  /// The commuter's consent for the driver to complete away from the
  /// drop-off point. The driver still ends the trip; the fare stays as quoted.
  Future<void> _requestStop() async {
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ArangDialog(
        title: 'Get off early?',
        content: const Text(
          'Your driver can then end the trip before your drop-off point, '
          'wherever it is safe to stop. The fare stays as quoted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep riding'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Get off early'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await liveRides.requestStopHere();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not ask to stop. Try again.')),
        );
      }
    }
  }

  /// Takes back "Get off early": the driver's 100 m rule applies again.
  Future<void> _keepRiding() async {
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides == null) return;
    try {
      await liveRides.cancelStopRequest();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update. Try again.')),
        );
      }
    }
  }

  bool _reportOpen = false;
  bool _ratingPending = false;

  void _openRating() {
    if (!mounted) return;
    if (_reportOpen) {
      _ratingPending = true;
      return;
    }
    context.go('/rating');
  }

  Future<void> _recordSos() async {
    if (_reportOpen) return;
    _reportOpen = true;
    final state = ref.read(demoStateProvider);
    final booking = state.activeBooking;
    final trip = state.liveTripId;
    try {
      await showTripSafetyReport(context, ref, driver: false);
    } finally {
      _reportOpen = false;
      if (mounted &&
          _ratingPending &&
          (state.liveTripId == null || state.liveTripId == trip) &&
          identical(booking, state.activeBooking) &&
          booking?.status != BookingStatus.cancelled) {
        _openRating();
      }
      _ratingPending = false;
    }
  }

  Future<void> _completeTrip(DemoBooking booking) async {
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides != null) {
      try {
        await liveRides.completeTrip();
        if (!mounted || booking.status == BookingStatus.cancelled) return;
        _openRating();
      } catch (_) {
        if (mounted && booking.status == BookingStatus.inProgress) {
          final state = ref.read(demoStateProvider);
          if (state.completionAvailableAt != _liveDeadline) {
            // The arrival was withdrawn or rescheduled while sending.
            _completionStarted = false;
            _handleLiveTripChange();
            return;
          }
          // No realtime update is guaranteed after a rejected/offline request.
          // Restore the action locally, without automatically resending it.
          setState(() {
            _completionStarted = false;
            _awaitingConfirmation = true;
            _secondsLeft = 0;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Could not confirm trip completion. Check your connection and try again.',
              ),
            ),
          );
        }
      }
      return;
    }
    // Cash is paid to the driver in person; there is nothing to charge.
    final state = ref.read(demoStateProvider);
    booking.completeTrip();
    state.bookingChanged();
    ref.read(chatRepositoryProvider).closeActiveTripThread();
    _openRating();
  }

  Future<void> _handleBack(BuildContext context) async {
    if (ref.read(demoStateProvider).activeBooking?.status !=
        BookingStatus.inProgress) {
      context.go('/trips');
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => ArangDialog(
        title: 'Leave active trip screen?',
        content: const Text(
          'The trip will stay active and can be resumed from Trips.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Stay'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave Screen'),
          ),
        ],
      ),
    );
    if (leave == true && context.mounted) context.go('/trips');
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(demoStateProvider);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBack(context);
      },
      child: Scaffold(
        body: ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            final booking = state.activeBooking;
            if (booking == null || booking.status != BookingStatus.inProgress) {
              final cancelled = booking?.status == BookingStatus.cancelled;
              return SafeArea(
                child: ListView(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  children: [
                    EmptyStateCard(
                      icon: cancelled ? Icons.cancel_outlined : Icons.route,
                      title: cancelled ? 'Trip cancelled' : 'No active trip',
                      message: cancelled
                          ? 'This ride has ended. Open Trips to review its status.'
                          : 'Open Trips to check your latest ride.',
                      actionLabel: 'View trips',
                      onAction: () => context.go('/trips'),
                    ),
                    if (cancelled) const AfterTripSos(driver: false),
                  ],
                ),
              );
            }
            final serverNow = ref.read(rideNowProvider)();
            final fixAge = state.driverLocationDisplayAge(serverNow);
            final silence = fixAge ?? state.driverLocationSilence;
            String? locationNotice(bool compact) {
              if (silence == null || silence <= const Duration(seconds: 15)) {
                return null;
              }
              if (state.liveDriverLocation == null) {
                return compact
                    ? 'Waiting for GPS'
                    : "Waiting for the driver's location";
              }
              final elapsed = silence.inSeconds < 60
                  ? '${silence.inSeconds} s'
                  : '${silence.inMinutes} min';
              if (serverNow == null || fixAge == null) {
                return compact
                    ? 'Received $elapsed ago'
                    : "Driver's location received $elapsed ago";
              }
              return compact
                  ? 'GPS $elapsed ago'
                  : "Driver's location last updated $elapsed ago";
            }

            final mapTop =
                MediaQuery.paddingOf(context).top + AppSizes.iconButton + 8;
            final google = AppConfig.isGoogleMapsConfigured && useGoogleStack;
            final hasMap = LiveMapView.hasRenderer && !_mapFailed;
            // Reserve a dedicated 80px for the pinned safety footer,
            // preserving the collapsed body space for ride controls. Larger
            // system font sizes need extra room without shrinking their text.
            final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
            final extraTextScale = (textScale - 1.3).clamp(0.0, 0.7);
            return DragSheetScaffold(
              sheetKey: _mapController.panelKey,
              fitCollapsedContent: true,
              collapsedHeight: min(
                410 + 100 * extraTextScale,
                MediaQuery.sizeOf(context).height - mapTop - 64,
              ),
              handleSemanticLabel: 'Trip details',
              // Safety must be hit-testable even when preceding trip details
              // overflow the collapsed peek at an enlarged font size.
              // Keep this footer during arrival/payment too.
              footer: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SosHoldButton(onCompleted: _recordSos),
                  if (hasMap) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Center(
                      child: Text(
                        google
                            ? 'Routing: Google Routes API'
                            : '© MapTiler © OpenStreetMap contributors · routing: openrouteservice when available',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 9,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              background: RoutePreviewMap(
                fallbackTop: mapTop,
                controller: _mapController,
                from: state.pickup.coordinate,
                to: state.destination!.coordinate,
                height: double.infinity,
                borderRadius: BorderRadius.zero,
                showCaption: false,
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
              handleTrailing: !hasMap
                  ? null
                  : ArangIconButton(
                      icon: Icons.center_focus_strong,
                      tooltip: 'Center route',
                      onPressed: () => _mapController.fitRoute(),
                    ),
              overlay: [
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 8,
                  left: 14,
                  child: ArangIconButton(
                    icon: Icons.arrow_back,
                    tooltip: 'Back',
                    onPressed: () => _handleBack(context),
                  ),
                ),
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 8,
                  left: 70,
                  child: const _TripStatusPill(),
                ),
              ],
              sheetBuilder: (context, expanded) => _ActiveTripSheetBody(
                booking: booking,
                compactPeek: !expanded && textScale > 1.3,
                locationNotice: locationNotice(!expanded && textScale > 1.3),
                expanded: expanded,
                etaFallback: state.forceEtaFallback,
                driverName: state.liveDriverName ?? 'Your driver',
                todaName: state.liveTodaName,
                driverAvatarUrl: state.liveCounterpartAvatarUrl,
                tripId: state.liveTripId,
                awaitingConfirmation:
                    _awaitingConfirmation || _completionStarted,
                finishing: _completionStarted,
                secondsLeft: _secondsLeft,
                canConfirmArrival:
                    ref.read(liveRideRepositoryProvider) == null ||
                    _secondsLeft <= 0,
                onConfirmArrival: _confirmArrival,
                onMessage: () => context.push('/chat/thread-active'),
                onCall: () => showTripCallSheet(context),
                // Live trips only: a demo trip has no server link to share.
                onShare: ref.read(liveRideRepositoryProvider) == null
                    ? null
                    : () => showTripShareSheet(context),
                onGetOffEarly: ref.read(liveRideRepositoryProvider) == null
                    ? null
                    : _requestStop,
                onKeepRiding: _keepRiding,
                stopRequested: state.riderRequestedStop,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TripStatusPill extends StatelessWidget {
  const _TripStatusPill();

  @override
  Widget build(BuildContext context) {
    // Height, not vertical padding. It sits beside the floating back button,
    // and padding-derived height left the two a few pixels apart -- close
    // enough to read as misaligned rather than as a deliberate difference.
    // Everything floating over the map is now AppSizes.iconButton tall.
    return Container(
      height: AppSizes.iconButton,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.94),
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.pill)),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 8,
            height: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.green,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text('In progress', style: AppTypography.label),
        ],
      ),
    );
  }
}

/// The content of the active-trip sheet, and nothing else.
///
/// This was a StatefulWidget carrying its own AnimationController, drag
/// handling, snap-on-release and reduced-motion branch. All of that moved into
/// DragSheetScaffold -- it was extracted FROM here in the first place -- so
/// keeping a second copy meant two sheets in the same app that could drift
/// apart in feel. What is left is the part that was ever specific to a trip.
class _ActiveTripSheetBody extends StatelessWidget {
  const _ActiveTripSheetBody({
    required this.booking,
    required this.compactPeek,
    required this.locationNotice,
    required this.expanded,
    required this.todaName,
    required this.etaFallback,
    required this.driverName,
    this.driverAvatarUrl,
    this.tripId,
    required this.awaitingConfirmation,
    required this.finishing,
    required this.secondsLeft,
    required this.canConfirmArrival,
    required this.onConfirmArrival,
    required this.onMessage,
    required this.onCall,
    required this.onShare,
    this.onGetOffEarly,
    this.onKeepRiding,
    this.stopRequested = false,
  });

  final DemoBooking booking;
  final bool compactPeek;
  final String? locationNotice;
  final bool expanded;
  final String? todaName;
  final bool etaFallback;
  final String driverName;
  final String? driverAvatarUrl;
  final String? tripId;
  final bool awaitingConfirmation;
  final bool finishing;
  final int secondsLeft;
  final bool canConfirmArrival;
  final VoidCallback onConfirmArrival;
  final VoidCallback onMessage;
  final VoidCallback onCall;
  final VoidCallback? onShare;
  final VoidCallback? onGetOffEarly;
  final VoidCallback? onKeepRiding;
  final bool stopRequested;

  /// "2:54", not "174s". Past a minute, raw seconds stop being a duration a
  /// reader can feel.
  static String _countdown(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final minutes = seconds ~/ 60;
    final rest = (seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$rest';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!compactPeek && locationNotice != null) ...[
          Text(locationNotice!, style: AppTypography.caption),
          const SizedBox(height: AppSpacing.xs),
        ],
        // The driver's face sits to the left of the destination and
        // their name, so the person carrying the ride is the first
        // thing read rather than a line of caption text under an
        // address. Matches the avatar driver_matched_screen already
        // shows -- ArangAvatar falls back to initials on its own when
        // driverAvatarUrl is null, same as everywhere else this session
        // wired a real photo in.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: AppSpacing.sm),
              child: RatedAvatar(
                tripId: tripId,
                avatar: ArangAvatar(
                  name: driverName,
                  size: 44,
                  imageUrl: driverAvatarUrl,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    compactPeek
                        ? _compactTitle
                        : 'To ${booking.destinationName}',
                    maxLines: expanded ? null : 1,
                    overflow: expanded ? null : TextOverflow.ellipsis,
                    style: compactPeek
                        ? AppTypography.label
                        : Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    compactPeek
                        ? locationNotice ?? 'To ${booking.destinationName}'
                        : etaFallback
                        ? 'Route estimate unavailable'
                        : todaName == null
                        ? driverName
                        : '$driverName · $todaName',
                    maxLines: compactPeek ? 1 : null,
                    overflow: compactPeek ? TextOverflow.ellipsis : null,
                    style: AppTypography.caption,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (!compactPeek) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            !awaitingConfirmation
                ? 'On the way'
                : finishing
                ? 'Finishing your ride…'
                : canConfirmArrival
                ? 'Arrived · tap to finish'
                : 'At your destination',
            style: AppTypography.bodySm,
          ),
        ],

        // Detail only. What the ride costs and how far along it is are worth
        // reading, but neither is urgent.
        if (expanded) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            '${formatCentavos(booking.fareQuote.partyTotalCentavos)} · '
            '${booking.paymentMethod.label} · fare locked',
            style: AppTypography.bodySm,
          ),
          const SizedBox(height: AppSpacing.sm),
          if (awaitingConfirmation && canConfirmArrival && !finishing)
            const _ArrivedBanner()
          else if (!awaitingConfirmation) ...[
            const LinearProgressIndicator(minHeight: 3),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'On the way to your destination.',
              style: AppTypography.caption,
            ),
          ],
        ],

        if (!compactPeek &&
            awaitingConfirmation &&
            !finishing &&
            secondsLeft > 0) ...[
          const SizedBox(height: 4),
          Center(
            child: Text(
              'Finishing automatically in ${_countdown(secondsLeft)}',
              style: AppTypography.caption,
            ),
          ),
        ],

        // ALWAYS VISIBLE, collapsed or not. These were inside the expanded
        // branch, which meant SOS -- the control a rider reaches for when
        // something is going wrong inside a stranger's vehicle -- required
        // noticing the sheet could be dragged, and then dragging it. A safety
        // control behind a gesture is not a safety control.
        SizedBox(height: compactPeek ? AppSpacing.xs : AppSpacing.sm),
        if (awaitingConfirmation)
          // Finish takes the slot Chat and Call had. The tricycle has stopped
          // and the rider is looking at the driver, so "message" and "call" have
          // done their job; the only thing left to do is end the ride. Swapping
          // rather than appending keeps the peek the same height at the exact
          // moment the rider is also paying and climbing out.
          ArangButton(
            label: compactPeek ? 'Finish ride' : "I've arrived — finish ride",
            icon: compactPeek ? null : Icons.flag_outlined,
            onPressed: canConfirmArrival && !finishing
                ? onConfirmArrival
                : null,
          )
        else
          Row(
            children: [
              Expanded(
                child: ArangButton(
                  label: 'Chat',
                  icon: compactPeek ? null : Icons.chat_outlined,
                  variant: ArangButtonVariant.ghost,
                  onPressed: onMessage,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: ArangButton(
                  label: 'Call',
                  icon: compactPeek ? null : Icons.call_outlined,
                  variant: ArangButtonVariant.ghost,
                  onPressed: onCall,
                ),
              ),
            ],
          ),
        if (!compactPeek &&
            !awaitingConfirmation &&
            (onShare != null || onGetOffEarly != null))
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              if (onShare != null)
                TextButton.icon(
                  onPressed: onShare,
                  icon: const Icon(Icons.share_location_outlined),
                  label: const Text('Share trip'),
                ),
              if (onGetOffEarly != null && !stopRequested)
                TextButton.icon(
                  onPressed: onGetOffEarly,
                  icon: const Icon(Icons.front_hand_outlined),
                  label: const Text('Get off early'),
                ),
              if (onGetOffEarly != null && stopRequested)
                TextButton.icon(
                  onPressed: onKeepRiding,
                  icon: const Icon(Icons.undo),
                  label: const Text('Keep riding'),
                ),
            ],
          ),
        if (!compactPeek && !awaitingConfirmation && stopRequested)
          Text(
            'You asked to get off early. Your driver will end the trip where '
            'it is safe to stop.',
            style: AppTypography.caption,
          ),
      ],
    );
  }

  String get _compactTitle {
    if (finishing) return 'Finishing ride…';
    if (awaitingConfirmation) {
      return secondsLeft > 0
          ? 'Finishes in ${_countdown(secondsLeft)}'
          : 'Arrived';
    }
    return stopRequested ? 'Stop requested' : driverName;
  }
}

/// Shown once the tricycle reaches the drop-off point. The ride is not over
/// until the commuter says so.
class _ArrivedBanner extends StatelessWidget {
  const _ArrivedBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.greenFill,
        borderRadius: BorderRadius.all(Radius.circular(AppRadii.card)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.where_to_vote_outlined,
            size: 18,
            color: AppColors.greenDark,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              'You have reached your destination. Confirm to finish and see '
              'your receipt.',
              style: AppTypography.caption.copyWith(
                color: AppColors.greenDark,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
