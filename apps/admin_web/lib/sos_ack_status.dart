import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'admin_controller.dart';
import 'models.dart';
import 'widgets.dart';

const _target = int.fromEnvironment('SOS_ACK_TARGET_MINUTES');

String _durationLabel(Duration d) {
  final minutes = d.isNegative ? 0 : d.inMinutes;
  return minutes < 60 ? '${minutes}m' : '${minutes ~/ 60}h ${minutes % 60}m';
}

String ackWaitLabel(
  DateTime created,
  DateTime now, {
  int targetMinutes = _target,
}) {
  final waited = now.difference(created);
  final overdue = targetMinutes > 0 && waited.inMinutes >= targetMinutes;
  return '${overdue ? "Overdue for acknowledgment" : "Awaiting acknowledgment"} · ${_durationLabel(waited)}';
}

/// Local display only; no extra network reads, sounds, escalation or dispatch.
class SosWaitAge extends StatefulWidget {
  const SosWaitAge({required this.created, super.key});
  final DateTime created;
  @override
  State<SosWaitAge> createState() => _SosWaitAgeState();
}

class _SosWaitAgeState extends State<SosWaitAge> {
  Timer? _clock;
  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
      const Duration(seconds: 15),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(ackWaitLabel(widget.created, DateTime.now()));
}

typedef _Receipt = ({String? actor, DateTime at});
final _receipt = FutureProvider.autoDispose
    .family<_Receipt?, (AdminSession, String)>((ref, key) async {
      final (session, id) = key;
      if (session.role != AdminRole.lgu) return null;
      final repo = ref.watch(adminRepositoryProvider);
      if (repo == null) return null;
      return repo.firstSosAck(id, session);
    });

class SosAckStatus extends ConsumerWidget {
  const SosAckStatus({required this.report, required this.session, super.key});
  final SafetyReport report;
  final AdminSession session;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (report.status == ReportStatus.newReport) {
      return SosWaitAge(created: report.created);
    }
    // Acknowledgment history is LGU-only. A later status alone does not tell
    // us who acknowledged the report, when, or even whether it was acknowledged.
    if (session.role != AdminRole.lgu) return const SizedBox.shrink();
    final receipt = ref.watch(_receipt((session, report.id)));
    return receipt.when(
      data: (entry) => entry == null
          ? const SizedBox.shrink()
          : Text(
              'First acknowledgment: ${entry.actor ?? "Administrator unavailable"} · '
              '${shortTime(entry.at)} · after ${_durationLabel(entry.at.difference(report.created))}',
            ),
      loading: () => const SizedBox.shrink(),
      error: (_, _) => TextButton(
        onPressed: () => ref.invalidate(_receipt((session, report.id))),
        child: const Text('Acknowledgment history unavailable · Retry'),
      ),
    );
  }
}
