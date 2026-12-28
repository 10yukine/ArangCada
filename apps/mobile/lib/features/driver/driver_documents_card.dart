import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/repositories/driver_documents_repository.dart';

/// What a driver still has to do about their papers, on the home screen until
/// there is nothing left. Takes no room once everything is approved.
class DriverDocumentsCard extends ConsumerWidget {
  const DriverDocumentsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(driverRecordsProvider).asData?.value;
    final next = records?.nextStep(DateTime.now());
    if (next == null) return const SizedBox.shrink();
    final name = next.document?.label ?? '';
    final days = next.document?.daysLeft(DateTime.now()) ?? 0;
    final (
      icon,
      title,
      detail,
      action,
    ) = !records!.uploadsAvailable && next.step != PaperworkStep.waiting
        ? (
            Icons.description_outlined,
            switch (next.step) {
              PaperworkStep.sentBack => '$name was sent back',
              PaperworkStep.expired => '$name has expired',
              PaperworkStep.expiring => '$name expires soon',
              _ => 'Missing driver documents',
            },
            'Bring your documents to your LGU/TODA office. In-app uploads are unavailable.',
            'See documents',
          )
        : switch (next.step) {
            PaperworkStep.toSend => (
              Icons.upload_file,
              'Upload your documents now',
              '${next.count} of ${DriverDocument.required.length} still to send. '
                  'Your LGU/TODA office only has to check them.',
              'Upload documents',
            ),
            PaperworkStep.sentBack => (
              Icons.assignment_return_outlined,
              '$name was sent back',
              next.document?.rejectionReason ?? 'Send a new photo.',
              'Send a new photo',
            ),
            PaperworkStep.expired => (
              Icons.event_busy,
              '$name has expired',
              'You cannot take bookings until a renewed copy is approved.',
              'Renew it',
            ),
            PaperworkStep.expiring => (
              Icons.event_outlined,
              '$name expires ${days == 0 ? 'today' : 'in $days day${days == 1 ? '' : 's'}'}',
              'Send the renewed copy early. You can keep working while it is checked.',
              'Renew it',
            ),
            PaperworkStep.waiting => (
              Icons.hourglass_top,
              'Waiting for review',
              '${next.count} document${next.count == 1 ? '' : 's'} with your '
                  'LGU/TODA office. Nothing to do for now.',
              'See documents',
            ),
          };
    final urgent =
        next.step == PaperworkStep.sentBack ||
        next.step == PaperworkStep.expired;
    return Padding(
      // Only a visible reminder separates itself from the profile. The
      // availability section owns the space below (also when this is hidden).
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: urgent ? AppColors.danger : AppColors.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          onTap: () => _open(context, ref),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  icon,
                  color: urgent ? AppColors.danger : AppColors.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTypography.bodySm.copyWith(
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        action,
                        style: AppTypography.bodySm.copyWith(
                          fontWeight: FontWeight.w600,
                          color: AppColors.primary,
                        ),
                      ),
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

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    await context.push('/profile/driver-documents');
    if (context.mounted) ref.invalidate(driverRecordsProvider);
  }
}
