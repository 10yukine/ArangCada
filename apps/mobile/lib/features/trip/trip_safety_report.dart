import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/sos_hold_button.dart';
import '../../data/providers/repository_providers.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/ended_trip.dart';
import '../../data/remote/ride_time_client.dart';
import '../../domain/state/driver_trip_state_machine.dart';

/// Pin the report and any explicit retry to the ride that opened the sheet.
/// Don't read a disposed widget's ref after the user chooses a reason.
Future<void> showTripSafetyReport(
  BuildContext context,
  WidgetRef ref, {
  required bool driver,
  EndedTrip? ended,
}) {
  final rides = ref.read(liveRideRepositoryProvider);
  final state = ref.read(demoStateProvider);
  final trip = ended?.id ?? state.liveTripId;
  final now = ref.read(rideNowProvider);
  final owner = state.currentUser;
  bool sameAccount() =>
      owner?.email == state.currentUser?.email &&
      owner?.role == state.currentUser?.role;
  var retry = false;
  final demo = ref.read(safetyRepositoryProvider);
  return showSafetyReportFlow(
    context: context,
    driver: driver,
    connected: rides != null,
    accountChanges: state,
    canShowOutcome: () => state.currentUser == null || sameAccount(),
    onSubmit: demo.recordDemoAlert,
    onSubmitReason: rides == null
        ? null
        : (reason) {
            if (trip == null || !sameAccount()) {
              throw StateError('Trip unavailable');
            }
            bool canStart() {
              if (ended != null) return ended.isOpen(now());
              final current = state.liveTripId;
              if (current != null && current != trip) return false;
              final active = driver
                  ? state.driverTrip.status == DriverTripStatus.inProgress
                  : state.activeBooking?.status == BookingStatus.inProgress;
              if (trip == current && active) return true;
              // A ride can finish while the reason sheet is open. Only a
              // server-stamped end for this exact ride can extend access.
              final row = rides.activeTrip;
              return row != null &&
                  row['id'] == trip &&
                  EndedTrip.fromRow(row)?.isOpen(now()) == true;
            }

            if (!retry && !canStart()) {
              throw StateError('Trip unavailable');
            }
            // Only the explicit retry button re-enters this closure. The
            // repository must still own the key for this trip and reason.
            final send = rides.createSafetyReport(
              reason,
              tripId: trip,
              retry: retry,
            );
            retry = true;
            return send;
          },
  );
}
