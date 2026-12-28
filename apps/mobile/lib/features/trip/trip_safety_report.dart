import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/sos_hold_button.dart';
import '../../data/providers/repository_providers.dart';
import '../../domain/models/booking.dart';
import '../../domain/state/driver_trip_state_machine.dart';

/// Pin the report and any explicit retry to the ride that opened the sheet.
/// Don't read a disposed widget's ref after the user chooses a reason.
Future<void> showTripSafetyReport(
  BuildContext context,
  WidgetRef ref, {
  required bool driver,
}) {
  final rides = ref.read(liveRideRepositoryProvider);
  final state = ref.read(demoStateProvider);
  final trip = state.liveTripId;
  final demo = ref.read(safetyRepositoryProvider);
  return showSafetyReportFlow(
    context: context,
    driver: driver,
    connected: rides != null,
    onSubmit: demo.recordDemoAlert,
    onSubmitReason: rides == null
        ? null
        : (reason) {
            final active = driver
                ? state.driverTrip.status == DriverTripStatus.inProgress
                : state.activeBooking?.status == BookingStatus.inProgress;
            if (trip == null || trip != state.liveTripId || !active) {
              throw StateError('Trip unavailable');
            }
            return rides.createSafetyReport(reason);
          },
  );
}
