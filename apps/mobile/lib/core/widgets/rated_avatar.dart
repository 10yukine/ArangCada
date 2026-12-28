import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_typography.dart';
import '../../data/providers/repository_providers.dart';

/// The average shows in a small cell of its own under the photo. Use [RatedAvatar.own]
/// for the signed-in account and [tripId] for a trip participant.
class RatedAvatar extends ConsumerWidget {
  const RatedAvatar({required this.avatar, this.tripId, super.key})
    : _own = false;
  const RatedAvatar.own({required this.avatar, super.key})
    : tripId = null,
      _own = true;

  final bool _own;

  final Widget avatar;
  final String? tripId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A null trip ID means "me" on the server. Never put my average
    // beneath a passenger or driver while their trip ID is unavailable.
    final result = _own || tripId != null
        ? ref.watch(averageRatingProvider(tripId))
        : null;
    final rating = result?.value;
    final average = rating?.average;
    final text = rating == null ? '—' : average?.toStringAsFixed(1) ?? 'New';
    final subject = _own ? 'Your rating' : 'Rating';
    final label = result?.isLoading == true
        ? 'Loading rating'
        : rating == null
        ? '$subject is unavailable'
        : average == null
        ? 'The average appears after three ratings, updated daily.'
        : '$subject is $text out of 5 from ${rating.total} ratings';

    // The rating sits in its own cell below the photo, never on top of it,
    // so it stays readable over any picture and at large text sizes.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        avatar,
        const SizedBox(height: 4),
        Tooltip(
          message: label,
          child: Semantics(
            label: label,
            child: ExcludeSemantics(
              child: DecoratedBox(
                key: const Key('rated-avatar-cell'),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        average == null
                            ? Icons.star_outline_rounded
                            : Icons.star_rounded,
                        size: 13,
                        color: average == null
                            ? AppColors.textSecondary
                            : const Color(0xFFE89A00),
                      ),
                      const SizedBox(width: 2),
                      Text(
                        text,
                        maxLines: 1,
                        style: AppTypography.caption.copyWith(
                          fontSize: 11,
                          height: 1.2,
                          color: AppColors.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
