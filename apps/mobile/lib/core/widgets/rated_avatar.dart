import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_typography.dart';
import '../../data/providers/repository_providers.dart';

/// The badge overlaps the lower edge of the photo. Use [RatedAvatar.own]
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
    final rating = result?.asData?.value;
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

    // Reserve only the part of the badge below the photo. Both children
    // participate in layout so large text stays inside the tap target.
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.textScalerOf(context).scale(9),
          ),
          child: avatar,
        ),
        Tooltip(
          message: label,
          child: ExcludeSemantics(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
                boxShadow: const [
                  BoxShadow(
                    color: AppColors.shadowLight,
                    blurRadius: 3,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      average == null
                          ? Icons.star_outline_rounded
                          : Icons.star_rounded,
                      size: 13,
                      color: average == null
                          ? const Color(0xFF48586B)
                          : const Color(0xFFE89A00),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      text,
                      style: AppTypography.caption.copyWith(
                        fontSize: 11,
                        height: 1.2,
                        color: const Color(0xFF0F1A28),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
