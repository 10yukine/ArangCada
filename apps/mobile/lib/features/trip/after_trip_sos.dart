import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_dimensions.dart';
import '../../core/widgets/sos_hold_button.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/remote/ride_time_client.dart';
import '../../domain/models/ended_trip.dart';
import 'trip_safety_report.dart';

/// Rating and cancellation screens stay attached to their own trip. Home
/// can recover the latest end after the app clears the active trip ID.
class AfterTripSos extends ConsumerWidget {
  const AfterTripSos({required this.driver, this.home = false, super.key});

  final bool driver;
  final bool home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rides = ref.watch(liveRideRepositoryProvider);
    if (rides == null) return const SizedBox.shrink();
    final now = ref.watch(rideNowProvider);
    final state = ref.watch(demoStateProvider);
    return ListenableBuilder(
      listenable: rides,
      builder: (context, _) {
        final current = now();
        if (current == null) return const SizedBox.shrink();
        final selected = rides.activeTrip;
        final id = state.liveTripId ?? selected?['id'];
        if (!home && id == null) return const SizedBox.shrink();
        EndedTrip? latest;
        for (final row in [?selected, ...rides.trips]) {
          if (!home && row['id'] != id) continue;
          final trip = EndedTrip.fromRow(row);
          if (trip == null || !current.isBefore(trip.deadline)) continue;
          if (latest == null || trip.endedAt.isAfter(latest.endedAt)) {
            latest = trip;
          }
        }
        if (latest == null) return const SizedBox.shrink();
        return _TimedSos(
          key: ValueKey(latest.id),
          trip: latest,
          driver: driver,
          now: now,
        );
      },
    );
  }
}

class _TimedSos extends ConsumerStatefulWidget {
  const _TimedSos({
    required this.trip,
    required this.driver,
    required this.now,
    super.key,
  });
  final EndedTrip trip;
  final bool driver;
  final DateTime? Function() now;

  @override
  ConsumerState<_TimedSos> createState() => _TimedSosState();
}

class _TimedSosState extends ConsumerState<_TimedSos>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _timer?.cancel();
    final now = widget.now();
    final trip = widget.trip;
    if (now == null || !now.isBefore(trip.deadline)) {
      return const SizedBox.shrink();
    }
    // HTTP Date has whole-second precision. A fresh ended_at can be just
    // ahead of the clock estimate, with no further feed update to wake us.
    final waiting = now.isBefore(trip.endedAt);
    final boundary = waiting ? trip.endedAt : trip.deadline;
    _timer = Timer(boundary.difference(now), () => setState(() {}));
    if (waiting) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            trip.completed
                ? 'SOS for your completed ride'
                : 'SOS for your cancelled ride',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.xs),
          SosHoldButton(
            onCompleted: () => showTripSafetyReport(
              context,
              ref,
              driver: widget.driver,
              ended: trip,
            ),
          ),
        ],
      ),
    );
  }
}
