import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../admin_controller.dart';
import '../models.dart';
import '../widgets.dart';

/// What happens by itself when a driver reports a commuter. LGU only; the
/// server checks that again.
class AccountRulesPanel extends ConsumerStatefulWidget {
  const AccountRulesPanel({super.key});

  @override
  ConsumerState<AccountRulesPanel> createState() => _AccountRulesPanelState();
}

class _AccountRulesPanelState extends ConsumerState<AccountRulesPanel> {
  final _fields = [for (var i = 0; i < 3; i++) TextEditingController()];
  bool _ready = false;
  bool _saving = false;
  String? _message;

  static const _labels = [
    ('Pause for an unpaid fare', 'hours', 0, 72),
    ('Pause for damage to the tricycle', 'hours', 0, 72),
    ('Strikes before a report is marked for review', 'strikes', 1, 20),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rules = await ref.read(adminRepositoryProvider)?.loadAccountRules();
      if (!mounted || rules == null) return;
      setState(() {
        _fields[0].text = '${rules.unpaidFareHours}';
        _fields[1].text = '${rules.damageHours}';
        _fields[2].text = '${rules.strikesToReview}';
        _ready = true;
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'These could not be loaded.');
    }
  }

  Future<void> _save() async {
    final values = [for (final field in _fields) int.tryParse(field.text)];
    for (final (index, (label, _, low, high)) in _labels.indexed) {
      final value = values[index];
      if (value == null || value < low || value > high) {
        setState(() => _message = '$label: enter $low to $high.');
        return;
      }
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    String message;
    try {
      await ref
          .read(adminRepositoryProvider)!
          .saveAccountRules(
            AccountRules(
              unpaidFareHours: values[0]!,
              damageHours: values[1]!,
              strikesToReview: values[2]!,
            ),
          );
      message = 'Saved. New reports use these.';
    } catch (_) {
      message = 'Not saved. Try again.';
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _message = message;
    });
  }

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Commuter penalties',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        const Text(
          'A driver’s report pauses the commuter’s booking for this long. '
          'Dismissing the report lifts the pause. Set 0 to turn a pause off.',
        ),
        const SizedBox(height: 14),
        for (final (index, (label, unit, _, _)) in _labels.indexed) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: TextField(
              controller: _fields[index],
              enabled: _ready && !_saving,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(labelText: label, suffixText: unit),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_message case final message?) ...[
          Text(message),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: _ready && !_saving ? _save : null,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
    ),
  );
}
