import 'package:flutter/material.dart';

import '../widgets.dart';

typedef Suspension = ({String reason, DateTime? until});

/// Asks why, and for how long. The server ends a timed suspension by itself, so
/// nobody has to be at work on the day. Null when the person cancels.
Future<Suspension?> askForSuspension(BuildContext context, String name) =>
    showDialog<Suspension>(
      context: context,
      builder: (_) => _SuspensionDialog(name),
    );

class _SuspensionDialog extends StatefulWidget {
  const _SuspensionDialog(this.name);
  final String name;

  @override
  State<_SuspensionDialog> createState() => _SuspensionDialogState();
}

class _SuspensionDialogState extends State<_SuspensionDialog> {
  final _reason = TextEditingController();
  int? _days = 3;
  DateTime? _picked;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  DateTime? get _until =>
      _picked ??
      (_days == null ? null : DateTime.now().add(Duration(days: _days!)));

  Future<void> _pick() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      helpText: 'Last day of the suspension',
      firstDate: now,
      lastDate: DateTime(now.year + 2, now.month, now.day - 1),
    );
    if (day == null || !mounted) return;
    // Through the end of the day that was picked.
    setState(() => _picked = DateTime(day.year, day.month, day.day + 1));
  }

  @override
  Widget build(BuildContext context) {
    final until = _until;
    return AlertDialog(
      title: Text('Suspend ${widget.name}?'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (days, label) in const [
                    (1, '1 day'),
                    (3, '3 days'),
                    (7, '7 days'),
                    (30, '30 days'),
                    (null, 'Until lifted'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _picked == null && _days == days,
                      onSelected: (_) => setState(() {
                        _days = days;
                        _picked = null;
                      }),
                    ),
                  ChoiceChip(
                    label: const Text('Pick a date'),
                    selected: _picked != null,
                    onSelected: (_) => _pick(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                until == null
                    ? 'Stays suspended until an administrator lifts it.'
                    : 'Reactivates by itself on ${shortTime(until)}.',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _reason,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Reason',
                  hintText: 'Kept in the audit log',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _reason.text.trim().isEmpty
              ? null
              : () => Navigator.pop<Suspension>(context, (
                  reason: _reason.text.trim(),
                  until: _until,
                )),
          child: const Text('Suspend'),
        ),
      ],
    );
  }
}
