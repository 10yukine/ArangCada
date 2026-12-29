import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../admin_controller.dart';
import '../models.dart';
import '../session.dart';
import '../supabase_admin_repository.dart';
import '../widgets.dart';

/// Who did what and when: sign-ins, bookings, reports, papers and everything
/// administrators change. Read-only, for the LGU.
class AuditLogScreen extends ConsumerStatefulWidget {
  const AuditLogScreen({super.key});

  @override
  ConsumerState<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends ConsumerState<AuditLogScreen> {
  final _search = TextEditingController();
  List<AuditEntry> _entries = const [];
  String? _kind;
  DateTime? _upTo;
  bool _loading = false;
  bool _more = false;
  bool _failed = false;

  /// Which question the answer on its way belongs to. An old one is dropped.
  int _asked = 0;

  static const _kinds = {
    'sign_ins': 'Signing in and out',
    'bookings': 'Bookings and fares',
    'reports': 'Reports and reviews',
    'documents': 'Documents',
    'accounts': 'Accounts and archive',
    'settings': 'Settings',
  };

  @override
  void initState() {
    super.initState();
    _load(restart: true);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({required bool restart}) async {
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null || auth.value?.role != AdminRole.lgu) return;
    final asked = ++_asked;
    final last = restart ? null : _entries.lastOrNull;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await repository
          .loadAuditLog(
            kind: _kind,
            search: _search.text.trim(),
            after: last != null
                ? (at: last.at, id: last.id)
                : _upTo == null
                ? null
                : (at: _upTo!, id: null),
          )
          .timeout(const Duration(seconds: 20));
      if (!mounted || asked != _asked) return;
      setState(() {
        _entries = restart ? page : [..._entries, ...page];
        _more = page.length == SupabaseAdminRepository.auditPageSize;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || asked != _asked) return;
      setState(() {
        if (restart) _entries = const [];
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      helpText: 'Show this day and earlier',
      initialDate: _upTo?.subtract(const Duration(days: 1)) ?? now,
      firstDate: DateTime(2026),
      lastDate: now,
    );
    if (day == null || !mounted) return;
    _upTo = DateTime(day.year, day.month, day.day + 1);
    _load(restart: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading(
          title: 'Audit log',
          subtitle:
              'Sign-ins, bookings, reports and every change an administrator makes. Nobody can edit it.',
        ),
        const SizedBox(height: 22),
        if (auth.value?.role != AdminRole.lgu)
          const Panel(
            child: EmptyState(
              message: 'The audit log is for LGU administrators.',
            ),
          )
        else ...[
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 600;
              return Wrap(
                spacing: 16,
                runSpacing: 16,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: narrow ? constraints.maxWidth : 320,
                    child: TextField(
                      controller: _search,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _load(restart: true),
                      decoration: InputDecoration(
                        labelText: 'Search by name',
                        suffixIcon: IconButton(
                          tooltip: 'Search',
                          icon: const Icon(Icons.search),
                          onPressed: () => _load(restart: true),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: narrow ? constraints.maxWidth : 240,
                    child: DropdownButtonFormField<String?>(
                      initialValue: _kind,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Show'),
                      items: [
                        const DropdownMenuItem(child: Text('Everything')),
                        for (final MapEntry(:key, :value) in _kinds.entries)
                          DropdownMenuItem(value: key, child: Text(value)),
                      ],
                      onChanged: (value) {
                        _kind = value;
                        _load(restart: true);
                      },
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _pickDay,
                    icon: const Icon(Icons.event_outlined, size: 18),
                    label: Text(
                      _upTo == null
                          ? 'Any day'
                          : 'Up to ${longDate(_upTo!.subtract(const Duration(hours: 12)))}',
                    ),
                  ),
                  if (_upTo != null)
                    TextButton(
                      onPressed: () {
                        _upTo = null;
                        _load(restart: true);
                      },
                      child: const Text('Clear the day'),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 24),
          const Divider(height: 1),
          for (final (index, entry) in _entries.indexed) ...[
            if (index == 0 ||
                !DateUtils.isSameDay(
                  _entries[index - 1].at.toLocal(),
                  entry.at.toLocal(),
                ))
              Padding(
                padding: const EdgeInsets.only(top: 18, bottom: 6),
                child: Text(
                  longDate(entry.at.toLocal()),
                  style: theme.textTheme.titleMedium,
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 84,
                    child: Text(
                      clockTime(entry.at.toLocal()),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(auditSentence(entry)),
                        if (auditDetail(entry) case final detail?)
                          Text(detail, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_failed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Row(
                children: [
                  const Expanded(child: Text('The log could not be loaded.')),
                  TextButton(
                    onPressed: () => _load(restart: _entries.isEmpty),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            )
          else if (_entries.isEmpty)
            const EmptyState(message: 'Nothing matches.')
          else if (_more)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: OutlinedButton(
                onPressed: () => _load(restart: false),
                child: const Text('Show older'),
              ),
            ),
        ],
      ],
    );
  }
}

/// "Marco Dela Cruz accepted a ride with Ana Cruz".
String auditSentence(AuditEntry entry) {
  final target = entry.target;
  String about(String verb, [String between = '']) =>
      target == null ? verb : '$verb$between $target';
  final what = switch (entry.action) {
    'account.signed_in' => 'signed in',
    'account.signed_out' => 'signed out',
    'account.created' => 'opened an account',
    'ride.requested' => 'asked for a ride',
    'ride.accepted' => about('accepted a ride', ' with'),
    'ride.declined' => about('declined a ride', ' with'),
    'ride.assigned_on_retry' => 'was given another driver',
    'ride.arrived' => about('arrived at the pickup', ' for'),
    'ride.rider_confirmed_pickup' => about('confirmed the pickup', ' by'),
    'ride.started' => about('started a trip', ' with'),
    'ride.completed' => about('finished a trip', ' with'),
    'ride.cancelled_by_rider' ||
    'ride.cancelled_by_driver' => about('cancelled a ride', ' with'),
    'ride.expired' => about('closed an unanswered ride', ' of'),
    'ride.no_driver_available' => about('found no driver', ' for'),
    'ride.rider_requested_stop' => about('asked to stop the trip', ' with'),
    'ride.rider_cancelled_stop' => 'took back the stop request',
    'ride.share_link_created' => 'shared a tracking link',
    'ride.share_link_revoked' => 'ended a tracking link',
    'safety.sos_reported' => about('sent an SOS on a trip', ' with'),
    'chat.reported_with_consent' => about('reported a chat', ' with'),
    'complaint.filed' => about('reported'),
    'complaint.disputed' => 'disputed a report',
    'rating.given' => about('rated'),
    'profile.suspend' => about('suspended'),
    'profile.unsuspend' => about('reactivated'),
    'profile.suspension_end_set' => about(
      'set when the suspension ends',
      ' of',
    ),
    'driver.promote' => about('made a driver', ' of'),
    'driver.demote' => about('ended the driver access', ' of'),
    'driver.approve' || 'driver.activate' => about('approved the driver'),
    'driver.reject' => about('turned down the driver'),
    'driver.update_name' => about('changed the name', ' of'),
    'driver.update_record' => about('changed the driver record', ' of'),
    'driver_document.sent_by_driver' => 'sent in a document',
    'driver_document.uploaded' => about('uploaded a document', ' for'),
    'driver_document.approved' => about('approved a document', ' of'),
    'driver_document.rejected' => about('turned down a document', ' of'),
    'record.archived' =>
      target == null ? 'archived a record' : about('archived'),
    'record.restored' =>
      target == null ? 'restored a record' : about('restored'),
    'account_rules.updated' => 'changed the commuter penalties',
    'retention.setting_changed' => 'changed how long records are kept',
    'retention.run' => 'deleted records past their keeping period',
    'driver_document.retention_file_deleted' => about(
      'deleted an old document file past its keeping period',
      ' of',
    ),
    _ => about(switch (entry.action.split('.')) {
      ['complaint', final status] => 'marked a complaint $status',
      ['safety', final status] => 'marked an SOS $status',
      ['fare_class_claim', final status] => '$status a discount claim',
      ['admin_invite', final status] => '$status an administrator invite',
      ['driver_invite', final status] => '$status a driver invite',
      final parts => parts.join(' ').replaceAll('_', ' '),
    }, ':'),
  };
  return '${entry.actor} $what';
}

String? auditDetail(AuditEntry entry) {
  final detail = entry.detail?.trim();
  if (detail == null || detail.isEmpty) return null;
  return switch (entry.action) {
    'account.signed_in' ||
    'account.signed_out' => detail == 'browser' ? 'In a browser' : 'In the app',
    'account.created' => null,
    'retention.setting_changed' ||
    'retention.run' => retentionKindLabel(detail),
    'complaint.filed' => complaintCategoryLabel(detail),
    'record.archived' || 'record.restored'
        when recordKindLabel(detail) != 'Record' =>
      recordKindLabel(detail),
    final action when action.startsWith('driver_document.') =>
      documentTypeLabel(detail),
    _ => detail[0].toUpperCase() + detail.substring(1).replaceAll('_', ' '),
  };
}

/// Plain names for the kinds of record that retention_settings keeps.
String retentionKindLabel(String key) => switch (key) {
  'location_data' => 'Driver locations',
  'trip_places' => 'Trip places',
  'reports' => 'Safety reports and complaints',
  'approved_documents' => 'Replaced approved documents',
  _ => key.replaceAll('_', ' '),
};
