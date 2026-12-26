import 'package:flutter/material.dart';

/// Wide screens keep the queue visible; phones focus on one record at a time.
class ReviewWorkspace extends StatelessWidget {
  const ReviewWorkspace({
    super.key,
    required this.queue,
    required this.detail,
    required this.showDetail,
    required this.onBack,
  });
  final Widget queue;
  final Widget detail;
  final bool showDetail;
  final VoidCallback onBack;

  /// Narrower than this, the queue and the detail take turns.
  static const double sideBySideFrom = 840;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < sideBySideFrom) {
        if (!showDetail) return queue;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton.icon(
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back to queue'),
            ),
            const SizedBox(height: 12),
            detail,
          ],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 320, child: queue),
            const SizedBox(width: 24),
            Expanded(child: detail),
          ],
        ),
      );
    },
  );
}

class LabelValue extends StatelessWidget {
  const LabelValue(this.label, this.value, {super.key, this.width = 180});
  final String label;
  final String value;
  final double width;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(letterSpacing: .7, fontSize: 11.5),
        ),
        const SizedBox(height: 2),
        Text(value, style: Theme.of(context).textTheme.titleMedium),
      ],
    ),
  );
}
