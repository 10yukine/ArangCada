import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../admin_controller.dart';
import '../models.dart';
import '../session.dart';
import '../sos_ack_status.dart';
import '../supabase_admin_repository.dart' show VisiblePoll;
import '../theme.dart';
import '../widgets.dart';
import 'archive_screen.dart';
import 'shared_widgets.dart';
import 'suspension_dialog.dart';

class SafetyScreen extends ConsumerStatefulWidget {
  const SafetyScreen({super.key});
  @override
  ConsumerState<SafetyScreen> createState() => _SafetyScreenState();
}

class _SafetyScreenState extends ConsumerState<SafetyScreen> {
  String? selected;
  VisiblePoll? reportedChatPoll;
  bool refreshingChats = false;
  String? chatRefreshError;

  @override
  void initState() {
    super.initState();
    final session = auth.value;
    if (session?.role == AdminRole.lgu && (session?.connected ?? false)) {
      reportedChatPoll = VisiblePoll(
        const Duration(seconds: 30),
        () => unawaited(_refreshReportedChats()),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && reportedChatPoll!.visible) {
          unawaited(_refreshReportedChats());
        }
      });
    }
  }

  @override
  void dispose() {
    reportedChatPoll?.dispose();
    super.dispose();
  }

  Future<void> _refreshReportedChats() async {
    final session = auth.value;
    if (!mounted ||
        refreshingChats ||
        session?.role != AdminRole.lgu ||
        !(session?.connected ?? false)) {
      return;
    }
    setState(() => refreshingChats = true);
    try {
      await ref
          .read(adminProvider.notifier)
          .refreshReportedChats(
            session!,
            whileVisible: () => mounted && reportedChatPoll?.visible == true,
          );
      if (mounted && chatRefreshError != null) {
        setState(() => chatRefreshError = null);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => chatRefreshError =
              'Reported conversations could not be refreshed.',
        );
      }
    } finally {
      if (mounted) setState(() => refreshingChats = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(adminProvider);
    final session = auth.value!;
    final reports = ref.read(adminProvider.notifier).visibleReports(session);
    final complaints = ref
        .read(adminProvider.notifier)
        .visibleComplaints(session);
    final reportedChats = ref
        .read(adminProvider.notifier)
        .visibleReportedChats(session);
    if (selected != null && !reports.any((report) => report.id == selected)) {
      selected = null;
    }
    final active =
        reports.where((report) => report.id == selected).firstOrNull ??
        reports.firstOrNull;
    final list = Panel(
      child: reports.isEmpty
          ? const RecordsEmptyState(
              message: 'No safety reports in this scope.',
              what: 'Safety reports',
            )
          : Column(
              children: [
                for (final report in reports)
                  _ReportTile(
                    report: report,
                    selected: report.id == active?.id,
                    onTap: () => setState(() => selected = report.id),
                  ),
              ],
            ),
    );
    final detail = active == null
        ? const Panel(child: EmptyState(message: 'Select a report.'))
        : _SafetyDetail(active, key: ValueKey((session, active.id)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading(
          title: 'Safety reports',
          subtitle:
              'Review, acknowledge, investigate, and document responses without implying emergency-service dispatch.',
        ),
        const SizedBox(height: 22),
        ReviewWorkspace(
          queue: list,
          detail: detail,
          showDetail: selected != null,
          onBack: () => setState(() => selected = null),
        ),
        const SizedBox(height: 18),
        // Its own nav tab felt like too much weight for a non-emergency
        // channel -- owner's call, folded in here as a compact secondary
        // panel instead. Visible to both LGU and TODA (visibleComplaints()
        // already scopes it, same as the reports above) -- unlike reported
        // conversations, which stays LGU-only just below.
        _ComplaintsSection(complaints: complaints),
        if (session.role == AdminRole.lgu) ...[
          const SizedBox(height: 18),
          _ReportedConversationSection(
            reportedChats: reportedChats,
            connected: state.connected,
            refreshing: refreshingChats,
            refreshError: chatRefreshError,
            onRefresh: _refreshReportedChats,
          ),
        ],
      ],
    );
  }
}

class _ReportedConversationSection extends StatelessWidget {
  const _ReportedConversationSection({
    required this.reportedChats,
    required this.connected,
    required this.refreshing,
    required this.refreshError,
    required this.onRefresh,
  });

  final List<ReportedTripChat> reportedChats;
  final bool connected;
  final bool refreshing;
  final String? refreshError;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 14,
          runSpacing: 10,
          children: [
            Text(
              'Reported conversations · LGU only',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            OutlinedButton.icon(
              onPressed: connected && !refreshing ? onRefresh : null,
              icon: refreshing
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              label: Text(refreshing ? 'Refreshing…' : 'Refresh reports'),
            ),
          ],
        ),
        const SizedBox(height: 7),
        Text(
          'Only conversations explicitly reported and shared with participant consent are visible. Ordinary trip messages remain private.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        if (refreshError != null) ...[
          const SizedBox(height: 9),
          Text(
            refreshError!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.adminColor(AdminColors.danger),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (reportedChats.isEmpty)
          const EmptyState(message: 'No consented conversation reports.')
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth < 600
                  ? constraints.maxWidth
                  : (constraints.maxWidth - 12) / 2;
              return Wrap(
                spacing: 12,
                children: [
                  for (var i = 0; i < reportedChats.length; i++)
                    SizedBox(
                      width:
                          reportedChats.length.isOdd &&
                              i == reportedChats.length - 1
                          ? constraints.maxWidth
                          : width,
                      child: _ReportedConversationCard(
                        report: reportedChats[i],
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    ),
  );
}

class _ReportedConversationCard extends StatelessWidget {
  const _ReportedConversationCard({required this.report});

  final ReportedTripChat report;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      border: Border.all(color: context.adminColor(AdminColors.border)),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(report.reason, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 5),
        Text(
          'Reported by ${report.reporterName} · ${report.toda} · consent confirmed ${shortTime(report.consentedAt)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (report.messages.isEmpty)
          const Text('The reported conversation contained no saved messages.')
        else ...[
          Text(
            '${report.messages.length} '
            '${report.messages.length == 1 ? 'message' : 'messages'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => _viewConversation(context),
            child: const Text('View conversation'),
          ),
        ],
      ],
    ),
  );

  void _viewConversation(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Reported conversation',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(report.reason),
              const SizedBox(height: 16),
              for (final message in report.messages)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.adminColor(AdminColors.surface),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${message.senderRole} · ${message.senderName}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 5),
                      Text(message.body),
                      if (message.createdAt != null) ...[
                        const SizedBox(height: 5),
                        Text(
                          shortTime(message.createdAt!),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ReportTile extends StatelessWidget {
  const _ReportTile({
    required this.report,
    required this.selected,
    required this.onTap,
  });
  final SafetyReport report;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          color: selected
              ? context.adminColor(AdminColors.primaryTint)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (report.priority == 'critical') ...[
                  Icon(
                    Icons.priority_high,
                    size: 18,
                    color: context.adminColor(AdminColors.danger),
                  ),
                  const SizedBox(width: 5),
                ],
                Expanded(
                  child: Text(
                    safetyReportLabel(report.id),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(
                  reportStatusLabel(report.status),
                  tone: reportTone(report.status),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(report.summary, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (report.afterTrip) ...[
              const SizedBox(height: 4),
              Text(
                afterTripSosNote,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              '${report.toda} · ${shortTime(report.created)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
  );
}

class _SafetyDetail extends ConsumerStatefulWidget {
  const _SafetyDetail(this.report, {super.key});
  final SafetyReport report;
  @override
  ConsumerState<_SafetyDetail> createState() => _SafetyDetailState();
}

class _SafetyDetailState extends ConsumerState<_SafetyDetail> {
  SafetyReport get report => widget.report;
  bool _ackPending = false;
  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    safetyReportLabel(report.id),
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${report.toda} · submitted ${shortTime(report.created)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            StatusPill(
              reportStatusLabel(report.status),
              tone: reportTone(report.status),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(report.summary, style: Theme.of(context).textTheme.bodyLarge),
        if (report.afterTrip) ...[
          const SizedBox(height: 8),
          Text(
            afterTripSosNote,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
        const SizedBox(height: 18),
        Wrap(
          spacing: 22,
          runSpacing: 12,
          children: [
            LabelValue('Rider', report.rider),
            LabelValue('Driver', report.driver),
            LabelValue('TODA', report.toda),
            if (report.priority == 'critical')
              const LabelValue('Priority', 'Critical SOS'),
            if (report.latitude != null && report.longitude != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Reported location',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        context.go('/live-map?report=${report.id}'),
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    icon: const Icon(Icons.location_on_outlined, size: 18),
                    label: Text(
                      '${report.latitude!.toStringAsFixed(5)}, ${report.longitude!.toStringAsFixed(5)} · Show on map',
                    ),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 12),
        SosAckStatus(report: report, session: auth.value!),
        const SizedBox(height: 22),
        Text('Response log', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        for (final note in report.notes)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 19,
                  color: context.adminColor(AdminColors.success),
                ),
                const SizedBox(width: 9),
                Expanded(child: Text(note)),
              ],
            ),
          ),
        const SizedBox(height: 18),
        if (auth.value?.role != AdminRole.lgu)
          const StatusPill('Read-only · LGU manages safety report status')
        else
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton(
                onPressed: report.status == ReportStatus.resolved
                    ? null
                    : () => _updateReport(context, ref, ReportStatus.resolved),
                child: const Text('Mark resolved'),
              ),
              if (report.status == ReportStatus.newReport)
                OutlinedButton(
                  onPressed: _ackPending ? null : _acknowledge,
                  child: const Text('Acknowledge'),
                ),
              OutlinedButton(
                onPressed: () =>
                    _updateReport(context, ref, ReportStatus.investigating),
                child: const Text('Investigate'),
              ),
              OutlinedButton(
                onPressed: () =>
                    _updateReport(context, ref, ReportStatus.escalated),
                child: const Text('Escalate'),
              ),
              OutlinedButton(
                onPressed: () =>
                    _updateReport(context, ref, ReportStatus.dismissed),
                child: const Text('Dismiss'),
              ),
              if (report.status == ReportStatus.resolved ||
                  report.status == ReportStatus.dismissed)
                ArchiveButton(
                  kind: 'sos_report',
                  id: report.id,
                  title: safetyReportLabel(report.id),
                ),
            ],
          ),
      ],
    ),
  );

  Future<void> _acknowledge() async {
    if (_ackPending) return;
    setState(() => _ackPending = true);
    final session = auth.value;
    String message;
    try {
      final written = await ref
          .read(adminProvider.notifier)
          .acknowledgeNewReport(report.id);
      message = written
          ? 'Acknowledgment saved.'
          : 'No change: this report is no longer new or available.';
    } catch (_) {
      message =
          'Acknowledgment not confirmed. Check your connection and retry.';
    }
    if (!mounted) return;
    setState(() => _ackPending = false);
    if (identical(session, auth.value)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _updateReport(
    BuildContext context,
    WidgetRef ref,
    ReportStatus status,
  ) async {
    // Take the version on screen now. A realtime reload while the dialog is
    // open replaces the widget's report, and sending that newer version would
    // let this change overwrite another administrator's (race fix S1).
    final id = report.id;
    final expectedUpdatedAt = report.serverUpdatedAt;
    final admin = ref.read(adminProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final note = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Set status to ${reportStatusLabel(status)}?'),
        content: TextField(
          controller: note,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Response note',
            hintText: 'Add context for the audit trail',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    // The panel may be replaced while the dialog is open or after a refusal,
    // so use only what was taken before it opened.
    if (confirm == true) {
      try {
        await admin.transitionReport(
          id,
          status,
          note.text,
          expectedUpdatedAt: expectedUpdatedAt,
        );
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '$id is now ${reportStatusLabel(status).toLowerCase()}.',
            ),
          ),
        );
      } on StaleReportException catch (error) {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
      } catch (_) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('This safety report could not be updated.'),
          ),
        );
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => note.dispose());
  }
}

// Folded into Safety reports as a compact secondary panel (owner's call) --
// see _ComplaintsSection below. _ComplaintTile and
// _ComplaintDetail stay, reused there unchanged.
class _ComplaintsSection extends StatelessWidget {
  const _ComplaintsSection({required this.complaints});
  final List<Complaint> complaints;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Complaints', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          'Non-emergency issues that a rider or driver filed about the '
          'other, such as lateness or a disputed fare. Anything about '
          'safety goes to the reports above.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (complaints.isEmpty)
          const RecordsEmptyState(
            message: 'No complaints in this scope.',
            what: 'Complaints',
          )
        else
          for (final complaint in complaints)
            _ComplaintTile(
              complaint: complaint,
              selected: false,
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => Dialog(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: SingleChildScrollView(
                      child: _ComplaintDetail(complaint),
                    ),
                  ),
                ),
              ),
            ),
      ],
    ),
  );
}

class _ComplaintTile extends StatelessWidget {
  const _ComplaintTile({
    required this.complaint,
    required this.selected,
    required this.onTap,
  });
  final Complaint complaint;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          color: selected
              ? context.adminColor(AdminColors.primaryTint)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    complaintCategoryLabel(complaint.category),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                StatusPill(
                  reportStatusLabel(complaint.status),
                  tone: reportTone(complaint.status),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${complaint.complainantName} about ${complaint.respondentName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 2),
            Text(
              '${complaint.toda} · ${shortTime(complaint.created)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
  );
}

class _ComplaintDetail extends ConsumerWidget {
  const _ComplaintDetail(this.complaint);
  final Complaint complaint;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    complaintCategoryLabel(complaint.category),
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${complaint.toda} · submitted ${shortTime(complaint.created)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            StatusPill(
              reportStatusLabel(complaint.status),
              tone: reportTone(complaint.status),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          complaint.description,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 22,
          runSpacing: 12,
          children: [
            LabelValue(
              complaint.complainantRole == 'driver' ? 'Driver' : 'Commuter',
              complaint.complainantName,
            ),
            LabelValue(
              complaint.complainantRole == 'driver' ? 'Commuter' : 'Driver',
              complaint.respondentName,
            ),
            LabelValue('TODA', complaint.toda),
          ],
        ),
        if (complaint.answer case final answer?) ...[
          const SizedBox(height: 18),
          Text(
            '${complaint.respondentName} disputes this',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(answer),
        ],
        if (complaint.pausedUntil case final until?) ...[
          const SizedBox(height: 18),
          Text(
            !complaint.strikeStands
                ? 'The booking pause from this report was lifted.'
                : 'This report paused the commuter’s booking until '
                      '${shortTime(until)}. Dismissing it lifts the pause.',
          ),
          if (complaint.strikes > 0)
            Text(
              '${complaint.strikes} '
              '${complaint.strikes == 1 ? 'strike stands' : 'strikes stand'} '
              'against this commuter'
              '${complaint.needsReview ? '. Time to review the account.' : '.'}',
              style: complaint.needsReview
                  ? TextStyle(
                      color: context.adminColor(AdminColors.danger),
                      fontWeight: FontWeight.w600,
                    )
                  : null,
            ),
          if (complaint.suspended)
            Text(
              complaint.suspendedUntil == null
                  ? 'The account is suspended until an administrator lifts it.'
                  : 'The account is suspended until '
                        '${shortTime(complaint.suspendedUntil!)}.',
            ),
          if (auth.value?.role == AdminRole.lgu &&
              complaint.respondentId != null)
            TextButton(
              onPressed: () => complaint.suspended
                  ? _liftSuspension(context, ref, complaint.respondentId!)
                  : _suspendCommuter(context, ref, complaint),
              child: Text(
                complaint.suspended
                    ? 'Lift the suspension'
                    : 'Suspend this commuter…',
              ),
            ),
        ],
        const SizedBox(height: 22),
        Text('Response log', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        for (final note in complaint.notes)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 19,
                  color: context.adminColor(AdminColors.success),
                ),
                const SizedBox(width: 9),
                Expanded(child: Text(note)),
              ],
            ),
          ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton(
              onPressed: complaint.status == ReportStatus.resolved
                  ? null
                  : () => _updateComplaint(context, ref, ReportStatus.resolved),
              child: const Text('Mark resolved'),
            ),
            OutlinedButton(
              onPressed: () =>
                  _updateComplaint(context, ref, ReportStatus.acknowledged),
              child: const Text('Acknowledge'),
            ),
            OutlinedButton(
              onPressed: () =>
                  _updateComplaint(context, ref, ReportStatus.investigating),
              child: const Text('Investigate'),
            ),
            OutlinedButton(
              onPressed: () =>
                  _updateComplaint(context, ref, ReportStatus.dismissed),
              child: const Text('Dismiss'),
            ),
            if (complaint.status == ReportStatus.resolved ||
                complaint.status == ReportStatus.dismissed)
              ArchiveButton(
                kind: 'complaint',
                id: complaint.id,
                title: 'this complaint by ${complaint.complainantName}',
              ),
          ],
        ),
      ],
    ),
  );

  Future<void> _updateComplaint(
    BuildContext context,
    WidgetRef ref,
    ReportStatus status,
  ) async {
    // Take the version on screen now. A realtime reload while the dialog is
    // open replaces the widget's complaint, and sending that newer version would
    // let this change overwrite another administrator's (race fix S1).
    final id = complaint.id;
    final expectedUpdatedAt = complaint.serverUpdatedAt;
    final admin = ref.read(adminProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final note = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Set status to ${reportStatusLabel(status)}?'),
        content: TextField(
          controller: note,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Response note',
            hintText: 'Add context for the audit trail',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    // The panel may be replaced while the dialog is open or after a refusal,
    // so use only what was taken before it opened.
    if (confirm == true) {
      try {
        await admin.transitionComplaint(
          id,
          status,
          note.text,
          expectedUpdatedAt: expectedUpdatedAt,
        );
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Complaint is now ${reportStatusLabel(status).toLowerCase()}.',
            ),
          ),
        );
      } on StaleReportException catch (error) {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
      } catch (_) {
        messenger.showSnackBar(
          const SnackBar(content: Text('This complaint could not be updated.')),
        );
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => note.dispose());
  }
}

/// A longer penalty than the automatic pause is always a person's decision.
Future<void> _suspendCommuter(
  BuildContext context,
  WidgetRef ref,
  Complaint complaint,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final chosen = await askForSuspension(context, complaint.respondentName);
  if (chosen == null) return;
  try {
    await ref
        .read(adminProvider.notifier)
        .suspendAccount(
          complaint.respondentId!,
          until: chosen.until,
          reason: chosen.reason,
        );
    messenger.showSnackBar(const SnackBar(content: Text('Account suspended.')));
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Not suspended. Try again.')),
    );
  }
}

Future<void> _liftSuspension(
  BuildContext context,
  WidgetRef ref,
  String profileId,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(adminProvider.notifier).liftSuspension(profileId);
    messenger.showSnackBar(const SnackBar(content: Text('Suspension lifted.')));
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Not lifted. Try again.')),
    );
  }
}
