import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../core/widgets/empty_state_card.dart';
import '../../core/widgets/report_issue_sheet.dart';
import '../../core/widgets/section_card.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/repositories/account_rules_repository.dart';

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
  Future<(List<ReportAboutMe>, List<BlockedPerson>)>? _loading;

  Future<(List<ReportAboutMe>, List<BlockedPerson>)> _load(
    AccountRulesRepository repository,
  ) => (repository.reportsAboutMe(), repository.blockedPeople()).wait;

  void _reload() => setState(() => _loading = null);

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _answer(
    AccountRulesRepository repository,
    ReportAboutMe report,
  ) async {
    final text = TextEditingController();
    final statement = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your side'),
        content: TextField(
          controller: text,
          autofocus: true,
          minLines: 3,
          maxLines: 6,
          maxLength: 1000,
          decoration: const InputDecoration(
            labelText: 'What happened?',
            helperText:
                'Only the LGU/TODA office reads this. You can send it '
                'once.',
            helperMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, text.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (statement == null || statement.isEmpty || !mounted) return;
    try {
      await repository.answer(report.id, statement);
      if (!mounted) return;
      _say('Sent. The LGU/TODA office will decide.');
      _reload();
    } on PostgrestException catch (error) {
      if (mounted) _say(error.message);
    } catch (_) {
      if (mounted) _say('Not sent. Check your connection and try again.');
    }
  }

  Future<void> _unblock(
    AccountRulesRepository repository,
    BlockedPerson person,
  ) async {
    try {
      await repository.unblock(person.id);
      if (!mounted) return;
      _say('${person.name} can be matched with you again.');
      _reload();
    } catch (_) {
      if (mounted) _say('Not changed. Check your connection and try again.');
    }
  }

  static String _day(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final repository = ref.watch(accountRulesRepositoryProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Reports and blocks')),
      body: SafeArea(
        child: repository == null
            ? const Align(
                alignment: Alignment.topCenter,
                child: EmptyStateCard(
                  icon: Icons.shield_outlined,
                  title: 'Sign in to see this',
                  message: 'Demo accounts have no reports or blocks.',
                ),
              )
            : FutureBuilder(
                future: _loading ??= _load(repository),
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Align(
                      alignment: Alignment.topCenter,
                      child: EmptyStateCard(
                        icon: Icons.cloud_off,
                        title: 'Could not load this',
                        message: 'Check your connection and try again.',
                        actionLabel: 'Retry',
                        onAction: _reload,
                      ),
                    );
                  }
                  final (reports, blocked) = snapshot.data!;
                  return ListView(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    children: [
                      Text('Reports about you', style: AppTypography.h2),
                      const SizedBox(height: AppSpacing.xs),
                      if (reports.isEmpty)
                        const Text('Nobody has reported you.')
                      else
                        for (final report in reports)
                          _ReportCard(
                            report: report,
                            onAnswer: () => _answer(repository, report),
                          ),
                      const SizedBox(height: AppSpacing.xl),
                      Text('People you blocked', style: AppTypography.h2),
                      const SizedBox(height: AppSpacing.xs),
                      if (blocked.isEmpty)
                        const Text(
                          'Nobody. You can block someone from a trip you '
                          'shared, under Report an issue.',
                        )
                      else
                        for (final person in blocked)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(person.name),
                            trailing: TextButton(
                              onPressed: () => _unblock(repository, person),
                              child: const Text('Unblock'),
                            ),
                          ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report, required this.onAnswer});
  final ReportAboutMe report;
  final VoidCallback onAnswer;

  @override
  Widget build(BuildContext context) {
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
            if (paused != null)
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
