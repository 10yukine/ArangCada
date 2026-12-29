import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../admin_controller.dart';
import '../widgets.dart';

/// A replaced driver file that was never approved (or an approved one past
/// its kept period), waiting for, or failing, deletion from Storage.
class CleanupItem {
  const CleanupItem({
    required this.documentType,
    required this.queuedAt,
    required this.attempts,
    this.lastError,
    this.retention = false,
  });

  factory CleanupItem.fromRow(Map<String, dynamic> row) => CleanupItem(
    documentType: row['document_type'] as String?,
    queuedAt: DateTime.parse(row['queued_at'] as String).toLocal(),
    attempts: row['attempts'] as int? ?? 0,
    lastError: row['last_error'] as String?,
    retention: row['reason'] == 'retention',
  );

  final String? documentType;
  final DateTime queuedAt;
  final int attempts;
  final String? lastError;
  final bool retention;
}

/// Reads the queue; replaced in tests. Null when there is no connection.
final documentCleanupSourceProvider =
    Provider<Future<List<CleanupItem>> Function()?>((ref) {
      final client = ref.watch(adminRepositoryProvider)?.client;
      if (client == null) return null;
      return () async {
        final rows = await client
            .from('driver_document_file_cleanup')
            .select('document_type, queued_at, attempts, last_error, reason')
            .isFilter('deleted_at', null)
            .order('queued_at')
            .limit(100)
            .timeout(const Duration(seconds: 15));
        return [for (final row in rows) CleanupItem.fromRow(row)];
      };
    });

final documentCleanupProvider = FutureProvider.autoDispose<List<CleanupItem>?>((
  ref,
) async {
  final source = ref.watch(documentCleanupSourceProvider);
  return source == null ? null : await source();
}, retry: (_, _) => null);

/// Files waiting to be deleted from Storage, and any deletion that failed.
/// Nothing here deletes: the scheduled clean-up does, and retries failures.
class DocumentCleanupPanel extends ConsumerWidget {
  const DocumentCleanupPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(documentCleanupProvider);
    final small = Theme.of(context).textTheme.bodySmall;
    Widget retry() => TextButton(
      onPressed: () => ref.invalidate(documentCleanupProvider),
      child: const Text('Retry'),
    );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Document files waiting to be deleted',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Text(
            'Replaced files that were never approved are deleted after the '
            'new one is saved. Approved files are kept. A failed deletion is '
            'tried again automatically.',
            style: small,
          ),
          const SizedBox(height: 12),
          queue.when(
            skipLoadingOnRefresh: false,
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Loading the clean-up list',
                ),
              ),
            ),
            error: (_, _) => Row(
              children: [
                const Expanded(
                  child: Text('The clean-up list could not be loaded.'),
                ),
                retry(),
              ],
            ),
            data: (items) => items == null
                ? const EmptyState(message: 'Not connected.')
                : items.isEmpty
                ? const EmptyState(message: 'No files are waiting.')
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${items.length} waiting · '
                              '${items.where((i) => i.lastError != null).length} failed',
                              style: small,
                            ),
                          ),
                          retry(),
                        ],
                      ),
                      for (final item in items)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            item.lastError == null
                                ? Icons.schedule
                                : Icons.error_outline,
                          ),
                          title: Text(
                            '${(item.documentType ?? 'document').replaceAll('_', ' ')}'
                            '${item.retention ? ' (kept period over)' : ''}',
                          ),
                          subtitle: Text(
                            item.lastError == null
                                ? 'Waiting since ${longDate(item.queuedAt)}'
                                : 'Not deleted after ${item.attempts} '
                                      '${item.attempts == 1 ? 'try' : 'tries'} '
                                      '(${item.lastError}). It will be tried again.',
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
