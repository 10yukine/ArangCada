import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import 'arang_dialog.dart';

/// A non-emergency complaint category, paired with the server-side value
/// `create_complaint()` expects (`supabase/migrations/20260905020000_complaints.sql`).
class ComplaintCategory {
  const ComplaintCategory(this.value, this.label);

  final String value;
  final String label;
}

const commuterComplaintCategories = [
  ComplaintCategory('driver_late', 'Driver was late'),
  ComplaintCategory('unsafe_driving_non_emergency', 'Unsafe driving'),
  ComplaintCategory('rude_unprofessional', 'Rude or unprofessional'),
  ComplaintCategory('wrong_route', 'Wrong route taken'),
  ComplaintCategory('vehicle_condition', 'Vehicle condition'),
  ComplaintCategory('overcharged', 'Overcharged'),
  ComplaintCategory('other', 'Other'),
];

const driverComplaintCategories = [
  ComplaintCategory('unpaid_fare', 'Did not pay the fare'),
  ComplaintCategory('passenger_late', 'Passenger was late'),
  ComplaintCategory('rude_unprofessional', 'Rude or unprofessional'),
  ComplaintCategory('damaged_vehicle_non_emergency', 'Damaged vehicle'),
  ComplaintCategory('disputed_fare', 'Disputed fare'),
  ComplaintCategory('other', 'Other'),
];

String complaintCategoryLabel(String value) =>
    [
      ...driverComplaintCategories,
      ...commuterComplaintCategories,
    ].where((category) => category.value == value).firstOrNull?.label ??
    'Other';

/// Asks before blocking, because the answer changes who can be matched.
Future<void> _confirmBlock(
  BuildContext context,
  String who,
  Future<void> Function() onBlock,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Block this $who?'),
      content: Text(
        'You will not be matched with this $who again, and they are not told. '
        'With few drivers online, a ride can be harder to find. You can undo '
        'this in Profile, under Reports and blocks.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Block'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await onBlock();
    if (!messenger.mounted) return;
    messenger.showSnackBar(
      const SnackBar(content: Text('Blocked. Any trip now under way goes on.')),
    );
  } catch (error) {
    if (!messenger.mounted) return;
    final unavailable =
        error is PostgrestException &&
        const {'PGRST202', '42883'}.contains(error.code);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          unavailable
              ? 'Nobody was blocked. Contact your LGU/TODA office for help while in-app blocking is unavailable.'
              : 'Block not confirmed. Check Reports and blocks in Profile or contact your LGU/TODA office.',
        ),
      ),
    );
  }
}

/// Files a non-emergency complaint about the other trip participant.
///
/// Deliberately a separate sheet from `sos_hold_button.dart`'s
/// `showSafetyReportFlow` -- that one's red, alarming styling exists on
/// purpose to be reserved for actual danger. Reusing it here for "driver was
/// late" would train users to associate red with routine gripes, which is
/// exactly the outcome SOS's design was trying to avoid.
Future<void> showReportIssueFlow({
  required BuildContext context,
  required bool driver,
  required Future<void> Function(String category, String description)? onSubmit,
  Future<void> Function()? onBlock,
}) async {
  if (onSubmit == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Filing a report requires a connected account.'),
      ),
    );
    return;
  }

  final categories = driver
      ? driverComplaintCategories
      : commuterComplaintCategories;
  String? selectedCategory;
  final descriptionController = TextEditingController();
  final other = driver ? 'commuter' : 'driver';
  var block = false;

  final submitted = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              Icons.report_problem_outlined,
              color: AppColors.primary,
              size: 34,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Report an issue',
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'Not an emergency -- LGU/TODA administrators review this. For '
              'immediate danger, use SOS during the ride instead.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final category in categories)
                  ChoiceChip(
                    label: Text(category.label),
                    selected: selectedCategory == category.value,
                    onSelected: (_) =>
                        setSheetState(() => selectedCategory = category.value),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: descriptionController,
              minLines: 3,
              maxLines: 5,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'What happened?',
                alignLabelWithHint: true,
              ),
              onChanged: (_) => setSheetState(() {}),
            ),
            const SizedBox(height: AppSpacing.xs),
            FilledButton(
              onPressed:
                  selectedCategory == null ||
                      descriptionController.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(sheetContext, true),
              child: const Text('Submit report'),
            ),
            if (onBlock != null)
              TextButton(
                onPressed: () {
                  block = true;
                  Navigator.pop(sheetContext, false);
                },
                child: Text('Block this $other instead'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(sheetContext, false),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ),
  );

  if (block && onBlock != null && context.mounted) {
    return _confirmBlock(context, other, onBlock);
  }
  final category = selectedCategory;
  if (submitted != true || category == null || !context.mounted) return;
  try {
    await onSubmit(category, descriptionController.text.trim());
  } on Exception {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The report could not be sent. Please try again.'),
        ),
      );
    }
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => ArangDialog(
      icon: Icon(Icons.shield_outlined, color: AppColors.green),
      title: 'Report sent',
      content: const Text(
        'ArangCada administrators received your report and will follow up '
        'if needed.',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}
