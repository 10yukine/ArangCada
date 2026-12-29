import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import 'arang_dialog.dart';
import 'resizable_modal_sheet.dart';

class SosHoldButton extends StatefulWidget {
  const SosHoldButton({required this.onCompleted, super.key});

  /// Opens the reason/confirmation flow; it does not itself submit a report.
  final FutureOr<void> Function() onCompleted;

  @override
  State<SosHoldButton> createState() => _SosHoldButtonState();
}

class _SosHoldButtonState extends State<SosHoldButton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  bool _holding = false;
  bool _focusVisible = false;
  bool _flowOpen = false;
  bool _foreground = true;
  final _boundsKey = GlobalKey();
  final _downPointers = <int>{};
  int? _holdPointer;
  Offset? _holdPosition;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    // Observe additional contacts anywhere on the current view. A second
    // finger outside the button must invalidate the same physical hold.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointerEvent);
    // Reduced motion must never accelerate the safety hold.
    _controller =
        AnimationController(
          vsync: this,
          animationBehavior: AnimationBehavior.preserve,
          duration: const Duration(seconds: 3),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && _holding) {
            final position = _holdPosition;
            if (_foreground &&
                _holdPointer != null &&
                _downPointers.length == 1 &&
                position != null &&
                _inside(position)) {
              unawaited(_openReport());
            } else {
              _cancelHold();
            }
          }
        });
  }

  bool _inside(Offset position) {
    final box = _boundsKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    return (Offset.zero & box.size).contains(box.globalToLocal(position));
  }

  void _startHold(PointerDownEvent event) {
    if (!_foreground ||
        _flowOpen ||
        _holding ||
        _downPointers.isNotEmpty ||
        event.buttons != kPrimaryButton ||
        !_inside(event.position)) {
      return;
    }
    _downPointers.add(event.pointer);
    _holdPointer = event.pointer;
    _holdPosition = event.position;
    setState(() => _holding = true);
    _controller.forward(from: 0);
  }

  void _onPointerEvent(PointerEvent event) {
    if (!_foreground) return;
    if (event is PointerDownEvent) {
      _downPointers.add(event.pointer);
      if (_downPointers.length > 1) _cancelHold();
    } else if (event is PointerMoveEvent && event.pointer == _holdPointer) {
      _holdPosition = event.position;
      // Use the current render bounds, not the displacement from where
      // the thumb landed (or a stale local coordinate during layout).
      if (event.buttons != kPrimaryButton || !_inside(event.position)) {
        _cancelHold();
      }
    } else if (event is PointerUpEvent ||
        event is PointerCancelEvent ||
        event is PointerRemovedEvent) {
      _downPointers.remove(event.pointer);
      if (event.pointer == _holdPointer) _cancelHold();
    }
  }

  void _cancelHold() {
    _holdPointer = null;
    _holdPosition = null;
    if (!_holding) return;
    setState(() => _holding = false);
    _controller.animateBack(0, duration: const Duration(milliseconds: 160));
    // Keep tracking the original contact(s) until released. Re-entry or
    // lifting only one of two fingers cannot silently restart the timer.
  }

  // Both paths open the same confirmation flow. Reserve it synchronously
  // before any Navigator animation or async operation can permit another tap.
  Future<void> _openReport() async {
    if (!mounted || !_foreground || _flowOpen) return;
    setState(() {
      _flowOpen = true;
      _holding = false;
    });
    _holdPointer = null;
    _holdPosition = null;
    _controller.reset();
    try {
      await widget.onCompleted();
    } finally {
      if (mounted) setState(() => _flowOpen = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _cancelHold();
      // The platform may cancel all pointers while suspended without
      // delivering their releases. Only a new down after resuming can hold.
      _downPointers.clear();
    }
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointerEvent);
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      enabled: !_flowOpen,
      onShowFocusHighlight: (visible) =>
          setState(() => _focusVisible = visible),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => _openReport(),
        ),
      },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Semantics(
          button: true,
          enabled: !_flowOpen,
          label: 'SOS, hold for 3 seconds',
          value: _holding ? '${(_controller.value * 100).round()}% held' : null,
          hint: 'Opens report choices without holding, then confirm.',
          onTap: _flowOpen ? null : _openReport,
          child: ExcludeSemantics(
            // Claim the pointer immediately so an enclosing scrolling panel
            // can't consume a drag that started on the safety control.
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              gestures: {
                EagerGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      EagerGestureRecognizer
                    >(
                      () => EagerGestureRecognizer(
                        allowedButtonsFilter: (buttons) =>
                            buttons == kPrimaryButton,
                      ),
                      (_) {},
                    ),
              },
              child: Listener(
                key: const Key('sos-hold-target'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: _startHold,
                child: Container(
                  key: _boundsKey,
                  width: double.infinity,
                  height: AppSizes.buttonHeight,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(
                      color: _focusVisible
                          ? AppColors.danger
                          : AppColors.dangerBorder,
                      width: _focusVisible ? 2 : 1,
                    ),
                    borderRadius: const BorderRadius.all(
                      Radius.circular(AppRadii.pill),
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          key: const Key('sos-button-fill'),
                          widthFactor: _controller.value,
                          heightFactor: 1,
                          child: ColoredBox(color: AppColors.danger),
                        ),
                      ),
                      _SosLabel(color: AppColors.danger),
                      ClipRect(
                        clipper: _SosFillClipper(_controller.value),
                        child: _SosLabel(color: AppColors.onDanger),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SosLabel extends StatelessWidget {
  const _SosLabel({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.sos, size: 18, color: color),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Hold for 3 seconds',
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SosFillClipper extends CustomClipper<Rect> {
  const _SosFillClipper(this.progress);

  final double progress;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * progress, size.height);

  @override
  bool shouldReclip(_SosFillClipper oldClipper) =>
      oldClipper.progress != progress;
}

Future<void> showSafetyReportFlow({
  required BuildContext context,
  required bool driver,
  required Future<void> Function() onSubmit,
  Future<void> Function(String reason)? onSubmitReason,
  bool connected = false,
  Listenable? accountChanges,
  bool Function()? canShowOutcome,
}) async {
  final reasons = driver
      ? const [
          'Passenger threat or harassment',
          'Refusing to pay fare',
          'Damaging tricycle or property',
          'Unsafe passenger behavior',
          'Other emergency',
        ]
      : const [
          'Unsafe driving',
          'Wrong route',
          'Harassment or threat',
          'Other emergency',
        ];
  String? selectedReason;
  bool committing = false;
  // The trip card can disappear while its sheet still belongs to the
  // navigator. Use the surviving overlay for the outcome, not the card.
  final deliveryContext = Navigator.of(
    context,
    rootNavigator: true,
  ).overlay!.context;
  final launcher = ModalRoute.of(context);
  final messenger = ScaffoldMessenger.of(deliveryContext);

  // A router redirect removes the modal together with its page. Deliver a
  // short receipt on the replacement scaffold, never in another account.
  Future<void> showOutcome(_ReportResult status) async {
    await WidgetsBinding.instance.endOfFrame;
    if (!messenger.mounted || canShowOutcome?.call() == false) return;
    final message = switch (status) {
      _ReportResult.sent =>
        connected
            ? 'Administrators notified. Emergency services were not contacted.'
            : 'Safety report recorded locally.',
      _ReportResult.unconfirmed =>
        'Delivery not confirmed. If you are in danger now, call 911.',
      _ => 'Safety report not sent. If you are in danger now, call 911.',
    };
    final receipt = messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 8)),
    );
    void checkAccount() {
      if (messenger.mounted && canShowOutcome?.call() == false) receipt.close();
    }

    accountChanges?.addListener(checkAccount);
    await receipt.closed;
    accountChanges?.removeListener(checkAccount);
  }

  final submitted = await showResizableSheet<bool>(
    context: deliveryContext,
    resting: .84,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) => Padding(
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
              Icons.warning_amber_rounded,
              color: AppColors.danger,
              size: 38,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              driver ? 'Report passenger issue?' : 'Send emergency report?',
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              connected
                  ? 'Choose what happened. ArangCada LGU/TODA administrators '
                        'will receive the report; emergency services are not contacted.'
                  : 'Choose what happened. This internal build records the report '
                        'locally and does not contact emergency services.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.md),
            for (final reason in reasons) ...[
              Semantics(
                selected: selectedReason == reason,
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  onTap: () {
                    if (!committing) {
                      setSheetState(() => selectedReason = reason);
                    }
                  },
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: AppSizes.minTapTarget,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                    decoration: BoxDecoration(
                      color: selectedReason == reason
                          ? AppColors.dangerFill
                          : AppColors.surface,
                      border: Border.all(
                        color: selectedReason == reason
                            ? AppColors.danger
                            : AppColors.border,
                      ),
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    alignment: Alignment.center,
                    child: Text(reason, textAlign: TextAlign.center),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            const SizedBox(height: AppSpacing.xs),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: selectedReason == null
                  ? null
                  : () {
                      if (committing ||
                          ModalRoute.of(sheetContext)?.isCurrent != true) {
                        return;
                      }
                      committing = true;
                      Navigator.pop(sheetContext, true);
                    },
              child: Text(
                connected ? 'Send safety report' : 'Record safety report',
              ),
            ),
            TextButton(
              onPressed: () {
                if (committing ||
                    ModalRoute.of(sheetContext)?.isCurrent != true) {
                  return;
                }
                committing = true;
                Navigator.pop(sheetContext, false);
              },
              child: Text(
                driver ? 'Cancel — back to trip' : 'Cancel — I’m safe',
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (submitted != true) {
    if (submitted == null && launcher?.isActive == false) {
      await showOutcome(_ReportResult.unavailable);
    }
    return;
  }

  Future<_ReportResult> send() async {
    try {
      if (onSubmitReason != null) {
        await onSubmitReason(selectedReason!);
      } else {
        await onSubmit();
      }
      return _ReportResult.sent;
    } on PostgrestException catch (error) {
      return switch (error.code) {
        '22023' => _ReportResult.closed,
        '42501' => _ReportResult.unavailable,
        _ => _ReportResult.unconfirmed,
      };
    } on StateError {
      return _ReportResult.unavailable;
    } on Exception {
      // A timeout can mean the receipt was lost. Do not claim delivery
      // or silently submit again.
      return _ReportResult.unconfirmed;
    }
  }

  while (true) {
    if (!deliveryContext.mounted) return;
    final result = send();
    final retry = await showDialog<bool>(
      context: deliveryContext,
      barrierDismissible: false,
      builder: (context) => FutureBuilder<_ReportResult>(
        future: result,
        builder: (context, snapshot) {
          final status = snapshot.hasError
              ? _ReportResult.unconfirmed
              : snapshot.data;
          void close(bool retry) {
            if (ModalRoute.of(context)?.isCurrent == true) {
              Navigator.pop(context, retry);
            }
          }

          final (title, message) = switch (status) {
            null => (
              connected ? 'Sending safety report…' : 'Recording safety report…',
              'If you are in danger now, call 911.',
            ),
            _ReportResult.closed => (
              'Safety report not sent',
              'A report may already have been sent, or this ride is closed to new reports. If you are in danger now, call 911.',
            ),
            _ReportResult.unavailable => (
              'Safety report not sent',
              'This ride is unavailable for a new report. If you are in danger now, call 911.',
            ),
            _ReportResult.unconfirmed => (
              'Delivery not confirmed',
              'Check your signal and try again. If you are in danger now, call 911.',
            ),
            _ReportResult.sent =>
              connected
                  ? (
                      'Administrators notified',
                      'ArangCada administrators received your safety report. '
                          'Police or emergency services were not contacted.',
                    )
                  : (
                      'Safety report recorded',
                      'The report was saved locally for prototype review. '
                          'No emergency service or administrator was contacted.',
                    ),
          };
          return PopScope(
            canPop: status != null,
            child: Semantics(
              liveRegion: true,
              child: ArangDialog(
                title: title,
                content: Text(message),
                actions: [
                  if (status != null)
                    TextButton(
                      onPressed: () => close(false),
                      child: Text(connected ? 'Close' : 'Back to trip'),
                    ),
                  if (status == _ReportResult.unconfirmed)
                    FilledButton(
                      onPressed: () => close(true),
                      child: const Text('Try again'),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (retry == null) {
      final status = await result;
      if (launcher?.isActive == false || !context.mounted) {
        await showOutcome(status);
      }
    }
    if (retry != true) return;
  }
}

enum _ReportResult { sent, unavailable, closed, unconfirmed }
