import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../core/widgets/arang_ui.dart';
import '../../core/widgets/report_issue_sheet.dart';
import '../../data/providers/repository_providers.dart';
import '../trip/after_trip_sos.dart';
import '../../data/remote/supabase_ride_repository.dart';
import '../../domain/state/driver_trip_state_machine.dart';

/// Mirrors [RatingScreen], rating the passenger instead of the driver.
///
/// This did not exist before: `completeTrip()` used to route straight to
/// Earnings, and `DriverTripStateMachine` had no transition out of
/// `completed` at all, so a driver returning to Home after finishing a trip
/// was stuck there with a non-functional online toggle. "Done" here is what
/// actually closes that gap, via `finishDriverTrip()`.
class DriverRatingScreen extends ConsumerStatefulWidget {
  const DriverRatingScreen({super.key});

  @override
  ConsumerState<DriverRatingScreen> createState() => _DriverRatingScreenState();
}

class _DriverRatingScreenState extends ConsumerState<DriverRatingScreen> {
  final _commentController = TextEditingController();
  int _selectedStars = 0;
  bool _submitting = false;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_selectedStars == 0 || _submitting) return;
    final liveRides = ref.read(liveRideRepositoryProvider);
    if (liveRides != null) {
      setState(() => _submitting = true);
      try {
        await liveRides.submitRating(
          stars: _selectedStars,
          comment: _commentController.text,
        );
      } on Exception {
        if (mounted) {
          setState(() => _submitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not send your rating. Try again.'),
            ),
          );
        }
        return;
      }
    }
    if (!mounted) return;
    ref
        .read(demoStateProvider)
        .submitDriverTripRating(_selectedStars, _commentController.text);
    setState(() => _submitting = false);
  }

  Future<void> _done() async {
    final state = ref.read(demoStateProvider);
    final liveRides = ref.read(liveRideRepositoryProvider);
    // Skipping the rating entirely is allowed -- the trip still has to
    // finish and hand the driver back to available either way.
    final messenger = ScaffoldMessenger.of(context);
    final goingOnline = liveRides?.finishDriverTrip();
    if (liveRides == null &&
        state.driverTrip.status == DriverTripStatus.completed) {
      state.finishDriverTrip();
    }
    context.go('/driver');
    try {
      await goingOnline;
    } on Exception {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(SupabaseRideRepository.driverOfflineNotice),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(demoStateProvider);
    return Scaffold(
      appBar: AppBar(
        // Same destination as Skip below -- this is a `go()` route with
        // nothing on the Navigator stack to pop to, so the arrow is an
        // explicit call to the same _done() the Skip button uses.
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Skip',
          onPressed: _done,
        ),
        title: const Text('Rate your passenger'),
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            if (state.driverTrip.status != DriverTripStatus.completed) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('No completed trip to rate.'),
                      const SizedBox(height: AppSpacing.md),
                      ArangButton(
                        label: 'Back to Home',
                        onPressed: () => context.go('/driver'),
                      ),
                    ],
                  ),
                ),
              );
            }
            final submitted = state.driverTripRating;
            final reportTripId = state.liveTripId;
            final rides = ref.read(liveRideRepositoryProvider);
            return ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                const AfterTripSos(driver: true),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  submitted == null
                      ? 'How was ${state.liveCommuterName ?? 'your passenger'}?'
                      : 'Thanks for your feedback',
                  textAlign: TextAlign.center,
                  style: AppTypography.display,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '${state.pickup.name} → '
                  '${state.destination?.name ?? 'Destination'}',
                  textAlign: TextAlign.center,
                  style: AppTypography.caption,
                ),
                const SizedBox(height: AppSpacing.xl),
                ArangStarRating(
                  value: submitted ?? _selectedStars,
                  onChanged: submitted == null
                      ? (star) => setState(() => _selectedStars = star)
                      : null,
                ),
                const SizedBox(height: AppSpacing.lg),
                if (submitted == null)
                  TextField(
                    controller: _commentController,
                    minLines: 3,
                    maxLines: 5,
                    maxLength: 240,
                    decoration: const InputDecoration(
                      labelText: 'Comment (optional)',
                      hintText: 'Tell us about the passenger',
                      alignLabelWithHint: true,
                    ),
                  )
                else if (state.driverTripRatingComment != null)
                  Text(
                    state.driverTripRatingComment!,
                    textAlign: TextAlign.center,
                    style: AppTypography.body,
                  ),
                const SizedBox(height: AppSpacing.lg),
                if (submitted == null) ...[
                  FilledButton(
                    onPressed: _selectedStars == 0 || _submitting
                        ? null
                        : _submit,
                    child: Text(_submitting ? 'Sending...' : 'Submit Rating'),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  TextButton(onPressed: _done, child: const Text('Skip')),
                ] else ...[
                  FilledButton(onPressed: _done, child: const Text('Done')),
                  const SizedBox(height: AppSpacing.xs),
                  TextButton(
                    onPressed: () => showReportIssueFlow(
                      context: context,
                      driver: true,
                      onBlock: rides == null || reportTripId == null
                          ? null
                          : () => rides.blockCounterpart(reportTripId),
                      onSubmit: rides == null || reportTripId == null
                          ? null
                          : (category, description) => rides.createComplaint(
                              reportTripId,
                              category,
                              description,
                            ),
                    ),
                    child: const Text('Report an issue with this trip'),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
