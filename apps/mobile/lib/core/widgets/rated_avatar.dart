import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_typography.dart';
import '../../data/providers/repository_providers.dart';

/// A profile photo with its owner's average rating under it: the signed-in
/// person's own, or the other person's on [tripId].
class RatedAvatar extends ConsumerWidget {
  const RatedAvatar({required this.avatar, this.tripId, super.key});

  final Widget avatar;
  final String? tripId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rating = ref.watch(averageRatingProvider(tripId)).value;
    if (rating == null) return avatar;
    final average = rating.average;
    // The server holds an average back until there are three ratings, since one
    // or two would give away who gave them.
    final text = average == null ? 'New' : average.toStringAsFixed(1);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        avatar,
        const SizedBox(height: 2),
        Semantics(
          label: average == null
              ? 'No average rating yet'
              : 'Rated $text out of 5 by ${rating.total} people',
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (average != null)
                const Icon(
                  Icons.star_rounded,
                  size: 14,
                  color: AppColors.primary,
                ),
              Text(text, style: AppTypography.caption),
            ],
          ),
        ),
      ],
    );
  }
}
