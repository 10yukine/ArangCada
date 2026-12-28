import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../core/widgets/empty_state_card.dart';
import '../../core/widgets/report_issue_sheet.dart';
import '../../core/widgets/resizable_modal_sheet.dart';
import '../../core/widgets/section_card.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/remote/ride_time_client.dart';
import '../../data/repositories/account_rules_repository.dart';
import '../../domain/models/demo_user.dart';
import 'support_topics.dart';

// Load these independently so either section remains usable during an outage.
final _reports = FutureProvider.autoDispose<List<ReportAboutMe>>(
  (ref) => ref.watch(accountRulesRepositoryProvider)!.reportsAboutMe(),
  retry: (_, _) => null,
);
final _blocks = FutureProvider.autoDispose<List<BlockedPerson>>(
  (ref) => ref.watch(accountRulesRepositoryProvider)!.blockedPeople(),
  retry: (_, _) => null,
);

bool _notDeployed(Object? error) =>
    error is PostgrestException &&
    const {'PGRST202', 'PGRST205', '42P01', '42883'}.contains(error.code);

/// Reports about the person, with a way to give their side, and the people
/// they asked not to be matched with.
class ReportsAndBlocksScreen extends ConsumerStatefulWidget {
  const ReportsAndBlocksScreen({super.key});

  @override
  ConsumerState<ReportsAndBlocksScreen> createState() =>
      _ReportsAndBlocksScreenState();
}

class _ReportsAndBlocksScreenState
    extends ConsumerState<ReportsAndBlocksScreen> {
  final _pending = <String>{};
  final _drafts = <String, String>{};

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _answer(
    AccountRulesRepository repository,
    ReportAboutMe report,
  ) async {
    var text = _drafts[report.id] ?? '';
    final statement = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: const Text('Your side'),
          content: TextFormField(
            initialValue: text,
            onChanged: (value) => update(() => text = value),
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            maxLength: 1000,
            decoration: const InputDecoration(
              labelText: 'What happened?',
              helperText:
                  'Only the LGU/TODA office reads this. You can send it '
                  'once.',
              helperMaxLines: 4,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, text.trim()),
              child: const Text('Send'),
            ),
          ],
        ),
      ),
    );
    if (statement == null || statement.isEmpty || !mounted) return;
    if (!identical(ref.read(accountRulesRepositoryProvider), repository) ||
        !_pending.add(report.id)) {
      return;
    }
    setState(() => _drafts[report.id] = statement);
    try {
      await repository.answer(report.id, statement);
      if (!mounted) return;
      _drafts.remove(report.id);
      _say('Sent. The LGU/TODA office will decide.');
    } catch (_) {
      if (mounted) {
        _say(
          'Checking whether your reply was saved. If it is missing, reopen your draft.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _pending.remove(report.id));
        ref.invalidate(_reports);
      }
    }
  }

  Future<void> _unblock(
    AccountRulesRepository repository,
    BlockedPerson person,
  ) async {
    if (_pending.contains(person.id)) return;
    setState(() => _pending.add(person.id));
    try {
      await repository.unblock(person.id);
      // The refreshed list confirms removal visually.
      if (mounted && MediaQuery.accessibleNavigationOf(context)) {
        _say('You unblocked ${person.name}.');
      }
    } catch (_) {
      if (mounted) {
        _say(
          'Checking your block list. If the name is still there, try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _pending.remove(person.id));
        ref.invalidate(_blocks);
      }
    }
  }

  static String _day(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    ref.listen(accountRulesRepositoryProvider, (previous, next) {
      if (!identical(previous, next)) {
        _drafts.clear();
        _pending.clear();
      }
    });
    final repository = ref.watch(accountRulesRepositoryProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Reports and blocks')),
      body: SafeArea(
        child: repository == null
            ? const EmptyStateCard(
                fullPage: true,
                icon: Icons.shield_outlined,
                title: 'Sign in to see this',
                message: 'Demo accounts have no reports or blocks.',
              )
            : _sections(repository),
      ),
    );
  }

  Widget _sections(AccountRulesRepository repository) {
    final reports = ref.watch(_reports);
    final blocks = ref.watch(_blocks);
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        Text('Reports about you', style: AppTypography.h2),
        const SizedBox(height: AppSpacing.xs),
        ...reports.when<List<Widget>>(
          skipLoadingOnRefresh: false,
          loading: () => [const LinearProgressIndicator()],
          error: (error, _) => [
            if (_notDeployed(error))
              _guide(
                'Reports are handled by your LGU/TODA office for now. Find the trip date and reference before you contact them.',
                Icons.history,
                'View trips',
                () {
                  final driver =
                      ref.read(demoStateProvider).currentUser?.role ==
                      DemoRole.driver;
                  context.go(driver ? '/driver/trips' : '/trips');
                },
              )
            else
              _retry('reports', () => ref.invalidate(_reports)),
          ],
          data: (items) => [
            if (items.isEmpty) const Text('No reports in the past year.'),
            for (final report in items)
              _ReportCard(
                report: report,
                onAnswer: _pending.contains(report.id)
                    ? null
                    : () => _answer(repository, report),
              ),
          ],
        ),
        const Divider(height: AppSpacing.xxl),
        Text('People you blocked', style: AppTypography.h2),
        const SizedBox(height: AppSpacing.xs),
        ...blocks.when<List<Widget>>(
          skipLoadingOnRefresh: false,
          loading: () => [const LinearProgressIndicator()],
          error: (error, _) => [
            if (_notDeployed(error))
              _guide(
                'In-app blocking is not available yet. For help with a specific rider or driver, contact your LGU/TODA office.',
                Icons.help_outline,
                'Read safety guide',
                _safetyGuide,
              )
            else
              _retry('block list', () => ref.invalidate(_blocks)),
          ],
          data: (items) => [
            if (items.isEmpty)
              const Text(
                'Nobody. You can block someone from a trip you shared, under Report an issue.',
              ),
            for (final person in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(person.name),
                trailing: TextButton(
                  onPressed: _pending.contains(person.id)
                      ? null
                      : () => _unblock(repository, person),
                  child: const Text('Unblock'),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _retry(String section, VoidCallback retry) => _guide(
    'Your $section could not be refreshed. Try again in a moment.',
    Icons.refresh,
    'Retry',
    retry,
  );

  Widget _guide(
    String message,
    IconData icon,
    String label,
    VoidCallback action,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(message, style: AppTypography.bodySm),
      const SizedBox(height: AppSpacing.sm),
      OutlinedButton.icon(
        onPressed: action,
        icon: Icon(icon),
        label: Text(label),
      ),
    ],
  );

  void _safetyGuide() {
    showResizableSheet<void>(
      context: context,
      resting: .49,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tripSafety.title, style: AppTypography.h2),
              const SizedBox(height: AppSpacing.sm),
              Text(tripSafety.answer),
              const SizedBox(height: AppSpacing.md),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// The server returns a pause only while it is active. Its snapshot can
// outlive the deadline if this screen stays open or the phone sleeps.
// Expire only the notice, without refreshing the report or inferring that
// the account is eligible to book.
final _pauseActive = Provider.autoDispose.family<bool, DateTime>((ref, until) {
  final now = ref.watch(rideNowProvider)() ?? DateTime.now();
  if (!until.isAfter(now)) return false;
  final expiry = Timer(until.difference(now), ref.invalidateSelf);
  final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(expiry.cancel);
  ref.onDispose(lifecycle.dispose);
  return true;
});

class _ReportCard extends ConsumerWidget {
  const _ReportCard({required this.report, required this.onAnswer});
  final ReportAboutMe report;
  final VoidCallback? onAnswer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paused = report.pausedUntil;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              complaintCategoryLabel(report.category),
              style: AppTypography.bodySm.copyWith(fontWeight: FontWeight.w600),
            ),
            Text(
              'Trip on ${_ReportsAndBlocksScreenState._day(report.tripAt)}',
              style: AppTypography.bodySm,
            ),
            if (paused != null && ref.watch(_pauseActive(paused)))
              Text(
                'Booking is paused until '
                '${_ReportsAndBlocksScreenState._day(paused)}, '
                '${TimeOfDay.fromDateTime(paused).format(context)}.',
                style: AppTypography.bodySm.copyWith(color: AppColors.danger),
              ),
            if (report.myAnswer case final answer?)
              Text('You said: $answer', style: AppTypography.bodySm)
            else if (report.closed)
              const Text('Closed by the LGU/TODA office.')
            else
              TextButton(
                onPressed: onAnswer,
                child: const Text('Dispute this report'),
              ),
          ],
        ),
      ),
    );
  }
}
