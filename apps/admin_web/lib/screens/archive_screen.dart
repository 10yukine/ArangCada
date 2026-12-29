import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../admin_controller.dart';
import '../models.dart';
import '../session.dart';
import '../widgets.dart';
import 'document_cleanup_panel.dart';

/// Records taken off the daily lists, each one a press away from coming back.
class ArchiveScreen extends ConsumerStatefulWidget {
  const ArchiveScreen({super.key});

  @override
  ConsumerState<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends ConsumerState<ArchiveScreen> {
  String _kind = 'all';
  String _query = '';
  String? _restoring;

  Future<void> _restore(ArchivedRecord record) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _restoring = record.id);
    try {
      await ref.read(adminProvider.notifier).restoreRecord(record);
      messenger.showSnackBar(
        SnackBar(content: Text('${record.title} is back on its list.')),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Not restored. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _restoring = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lgu = auth.value?.role == AdminRole.lgu;
    final records = ref
        .watch(adminProvider)
        .archived
        .where(
          (record) =>
              (_kind == 'all' || record.kind == _kind) &&
              '${record.title} ${record.toda ?? ''} ${record.reason}'
                  .toLowerCase()
                  .contains(_query),
        )
        .toList();
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading(
          title: 'Archive',
          subtitle:
              'Records off the daily lists, kept for three years. Nothing here is deleted by itself.',
        ),
        const SizedBox(height: 22),
        LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 600;
            return Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                SizedBox(
                  width: narrow ? constraints.maxWidth : 320,
                  child: TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search the archive',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (value) =>
                        setState(() => _query = value.trim().toLowerCase()),
                  ),
                ),
                SizedBox(
                  width: narrow ? constraints.maxWidth : 240,
                  child: DropdownButtonFormField<String>(
                    initialValue: _kind,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Show'),
                    items: [
                      const DropdownMenuItem(
                        value: 'all',
                        child: Text('Everything'),
                      ),
                      for (final kind in const [
                        'driver',
                        'complaint',
                        'sos_report',
                        'rating',
                      ])
                        DropdownMenuItem(
                          value: kind,
                          child: Text('${recordKindLabel(kind)}s'),
                        ),
                    ],
                    onChanged: (value) => setState(() => _kind = value!),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        Text(
          '${records.length} ${records.length == 1 ? 'record' : 'records'}',
          style: small,
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        if (records.isEmpty)
          const EmptyState(message: 'Nothing is archived here.')
        else
          for (final record in records) ...[
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              title: Text(record.title),
              subtitle: Text(
                [
                  '${recordKindLabel(record.kind)} · ${record.toda ?? 'No TODA'}',
                  record.reason,
                  'Archived ${longDate(record.archivedAt)} by ${record.archivedBy}. '
                      'Keep until ${longDate(record.keepUntil)}.',
                ].join('\n'),
              ),
              trailing: lgu
                  ? OutlinedButton(
                      onPressed: _restoring == null
                          ? () => _restore(record)
                          : null,
                      child: Text(
                        _restoring == record.id ? 'Restoring…' : 'Restore',
                      ),
                    )
                  : null,
            ),
            const Divider(height: 1),
          ],
        if (lgu) ...[const SizedBox(height: 24), const DocumentCleanupPanel()],
      ],
    );
  }
}

/// Takes one record off its list, after asking why. LGU only: shows nothing to
/// anyone else. [onDone] runs once the server has it.
class ArchiveButton extends ConsumerWidget {
  const ArchiveButton({
    required this.kind,
    required this.id,
    required this.title,
    this.onDone,
    super.key,
  });

  final String kind;
  final String id;
  final String title;
  final VoidCallback? onDone;

  Future<void> _archive(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final controller = ref.read(adminProvider.notifier);
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _ArchiveDialog(kind, title),
    );
    if (reason == null) return;
    try {
      await controller.archiveRecord(kind, id, reason);
      messenger.showSnackBar(
        const SnackBar(content: Text('Archived. Restore it from Archive.')),
      );
      onDone?.call();
    } on PostgrestException catch (error) {
      // 55000 and 22023 carry a sentence written for the administrator.
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            const ['55000', '22023'].contains(error.code)
                ? error.message
                : 'Not archived. Try again.',
          ),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Not archived. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      auth.value?.role != AdminRole.lgu
      ? const SizedBox.shrink()
      : TextButton.icon(
          onPressed: () => _archive(context, ref),
          icon: const Icon(Icons.archive_outlined, size: 18),
          label: const Text('Archive'),
        );
}

class _ArchiveDialog extends StatefulWidget {
  const _ArchiveDialog(this.kind, this.title);
  final String kind;
  final String title;

  @override
  State<_ArchiveDialog> createState() => _ArchiveDialogState();
}

class _ArchiveDialogState extends State<_ArchiveDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Archive ${widget.title}?'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.kind == 'driver'
                ? 'They leave the driver list and cannot take trips until you '
                      'restore them. Their records stay for three years.'
                : 'It leaves this list. You can restore it from Archive for '
                      'three years.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _reason,
            autofocus: true,
            maxLength: 300,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Reason'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _reason.text.trim().length < 3
            ? null
            : () => Navigator.pop(context, _reason.text.trim()),
        child: const Text('Archive'),
      ),
    ],
  );
}
