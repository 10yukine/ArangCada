import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'admin_controller.dart';
import 'alert_sound_stub.dart'
    if (dart.library.js_interop) 'alert_sound_web.dart';
import 'models.dart';
import 'screens/shared_widgets.dart';
import 'session.dart';
import 'sos_ack_status.dart';
import 'theme.dart';
import 'widgets.dart';

/// Puts every unanswered SOS in front of the administrator, over whatever
/// screen or dialog is open.
///
/// It reads the reports themselves, not the live event that announced them, so
/// nothing depends on catching that one moment: a report filed while the
/// connection was down appears with the next check, and one nobody answered is
/// still here after a reload. Setting it aside leaves a red bar on every
/// screen until the report is acknowledged.
class SosAlertHost extends ConsumerStatefulWidget {
  const SosAlertHost({
    required this.child,
    required this.onShowOnMap,
    super.key,
  });

  final Widget child;
  final void Function(SafetyReport report) onShowOnMap;

  /// How often the reports are read again in case a live event was missed.
  static const sweepEvery = Duration(seconds: 30);

  @override
  ConsumerState<SosAlertHost> createState() => _SosAlertHostState();
}

class _SosAlertHostState extends ConsumerState<SosAlertHost> {
  final _childKey = GlobalKey();
  AdminSession? _session;
  final _setAside = <String>{};
  // A TODA administrator cannot change a report's status, so "seen" is kept
  // for as long as this page is open.
  final _seen = <String>{};
  late final Timer _sweep;
  Timer? _tone;
  final _pending = <String>{};
  final _problems = <String, String>{};

  @override
  void initState() {
    super.initState();
    _session = auth.value;
    auth.addListener(_changed);
    _sweep = Timer.periodic(
      SosAlertHost.sweepEvery,
      (_) => ref.read(adminProvider.notifier).sweepSafetyReports(),
    );
  }

  @override
  void dispose() {
    auth.removeListener(_changed);
    _sweep.cancel();
    _tone?.cancel();
    super.dispose();
  }

  void _changed() {
    if (!identical(auth.value, _session)) {
      _session = auth.value;
      _setAside.clear();
      _seen.clear();
      _pending.clear();
      _problems.clear();
    }
    if (mounted) setState(() {});
  }

  void _ring(bool on) {
    if (on == (_tone != null)) return;
    _tone?.cancel();
    _tone = null;
    if (!on) return;
    playAlertTone();
    _tone = Timer.periodic(const Duration(seconds: 8), (_) => playAlertTone());
  }

  Future<void> _acknowledge(SafetyReport report) async {
    if (auth.value?.role != AdminRole.lgu) {
      setState(() => _seen.add(report.id));
      return;
    }
    if (!_pending.add(report.id)) return;
    final session = auth.value;
    setState(() => _problems.remove(report.id));
    try {
      await ref.read(adminProvider.notifier).acknowledgeNewReport(report.id);
      // True = accepted, false = not new/not present. A lost response must
      // leave this alert visible until an authoritative read or a safe retry.
      if (mounted && identical(session, auth.value)) _seen.add(report.id);
    } catch (_) {
      if (mounted && identical(session, auth.value)) {
        _problems[report.id] =
            'Not confirmed. Check your connection and press it again.';
      }
    } finally {
      if (mounted && identical(session, auth.value)) {
        setState(() => _pending.remove(report.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = auth.value;
    final state = ref.watch(adminProvider);
    final open = session == null || !state.connected
        ? const <SafetyReport>[]
        : [
            for (final report
                in ref.read(adminProvider.notifier).visibleReports(session))
              if (report.status == ReportStatus.newReport &&
                  report.priority != 'normal' &&
                  !_seen.contains(report.id))
                report,
          ];
    final front = open.where((r) => !_setAside.contains(r.id)).firstOrNull;
    _ring(front != null && state.desktopAlerts);
    SystemChrome.setApplicationSwitcherDescription(
      ApplicationSwitcherDescription(
        label: open.isEmpty
            ? 'ArangCada Admin'
            : '(${open.length}) SOS · ArangCada Admin',
      ),
    );
    return Stack(
      children: [
        Column(
          children: [
            if (session != null)
              ValueListenableBuilder<bool>(
                valueListenable: safetyFeedDown,
                builder: (context, down, _) => down
                    ? const _Bar(
                        icon: Icons.cloud_off,
                        text:
                            'Connection lost. New SOS alerts will show when '
                            'it returns.',
                      )
                    : const SizedBox.shrink(),
              ),
            if (front == null && open.isNotEmpty)
              _Bar(
                icon: Icons.sos,
                text: open.length == 1
                    ? '1 SOS is not acknowledged yet'
                    : '${open.length} SOS alerts are not acknowledged yet',
                action: 'Open',
                onPressed: () => setState(_setAside.clear),
              ),
            Expanded(
              child: KeyedSubtree(key: _childKey, child: widget.child),
            ),
          ],
        ),
        if (front != null) ...[
          const ModalBarrier(dismissible: false, color: Color(0x99000000)),
          Center(
            child: _SosCard(
              key: ValueKey(front.id),
              report: front,
              others: open.length - 1,
              canAcknowledge: session?.role == AdminRole.lgu,
              busy: _pending.contains(front.id),
              problem: _problems[front.id],
              onAcknowledge: () => _acknowledge(front),
              onSetAside: () => setState(() => _setAside.add(front.id)),
              onShowOnMap: front.latitude == null || front.longitude == null
                  ? null
                  : () {
                      setState(() => _setAside.add(front.id));
                      widget.onShowOnMap(front);
                    },
            ),
          ),
        ],
      ],
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.icon,
    required this.text,
    this.action,
    this.onPressed,
  });
  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFFA82920),
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(text, style: const TextStyle(color: Colors.white)),
              ),
            ),
            if (action case final label?)
              TextButton(
                onPressed: onPressed,
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                child: Text(label),
              ),
          ],
        ),
      ),
    ),
  );
}

class _SosCard extends StatelessWidget {
  const _SosCard({
    required this.report,
    required this.others,
    required this.canAcknowledge,
    required this.busy,
    required this.problem,
    required this.onAcknowledge,
    required this.onSetAside,
    required this.onShowOnMap,
    super.key,
  });

  final SafetyReport report;
  final int others;
  final bool canAcknowledge;
  final bool busy;
  final String? problem;
  final VoidCallback onAcknowledge;
  final VoidCallback onSetAside;
  final VoidCallback? onShowOnMap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final danger = context.adminColor(AdminColors.danger);
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'SOS alert',
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Material(
          color: context.adminColor(AdminColors.surface),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: danger, width: 3),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.sos, color: danger, size: 34),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'SOS from a ${report.reporterRole == 'driver' ? 'driver' : 'commuter'}',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: danger,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(report.summary, style: theme.textTheme.bodyLarge),
                if (report.afterTrip) ...[
                  const SizedBox(height: 8),
                  Text(
                    afterTripSosNote,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 22,
                  runSpacing: 10,
                  children: [
                    LabelValue('Commuter', report.rider),
                    LabelValue('Driver', report.driver),
                    LabelValue('TODA', report.toda),
                    LabelValue('Sent', shortTime(report.created)),
                  ],
                ),
                const SizedBox(height: 8),
                SosWaitAge(created: report.created),
                if (problem case final text?) ...[
                  const SizedBox(height: 12),
                  Text(text, style: TextStyle(color: danger)),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  autofocus: true,
                  onPressed: busy ? null : onAcknowledge,
                  style: FilledButton.styleFrom(backgroundColor: danger),
                  child: Text(
                    busy
                        ? 'Saving…'
                        : canAcknowledge
                        ? 'Acknowledge'
                        : 'I have seen this',
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: onShowOnMap,
                        child: Text(
                          onShowOnMap == null ? 'No location' : 'Show on map',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextButton(
                        onPressed: onSetAside,
                        child: const Text('Set aside'),
                      ),
                    ),
                  ],
                ),
                if (others > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    '$others more after this one',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
