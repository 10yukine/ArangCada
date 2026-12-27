import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';

/// A bottom-sheet handle that actually responds to being dragged, not just
/// tapped.
///
/// The grey pill at the top of a sheet reads as a drag affordance; before
/// this it was decoration in some sheets and tap-only in others, so the
/// thing it visually promised never happened. This widget keeps the tap
/// (for anyone who taps instead of drags) and adds a real vertical drag:
/// dragging up expands, dragging down collapses, judged by direction and a
/// small distance threshold rather than requiring a full sheet-height throw.
///
/// State stays owned by the caller (an `expanded` bool + a toggle), because
/// every sheet in this app already expresses "how much detail is showing"
/// that way. This widget only decides *when* to call it.
class SheetDragHandle extends StatefulWidget {
  const SheetDragHandle({
    required this.expanded,
    required this.onToggle,
    this.semanticLabel,
    this.trailing,
    this.onDragUpdate,
    this.onDragStart,
    this.onDragCancel,
    this.onIncrease,
    this.onDecrease,
    this.onDragEnd,
    super.key,
  });

  final bool expanded;
  final VoidCallback onToggle;
  final String? semanticLabel;
  final Widget? trailing;
  final VoidCallback? onDragStart;
  final VoidCallback? onDragCancel;
  final VoidCallback? onIncrease;
  final VoidCallback? onDecrease;
  final ValueChanged<double>? onDragUpdate;
  final ValueChanged<double>? onDragEnd;

  @override
  State<SheetDragHandle> createState() => _SheetDragHandleState();
}

class _SheetDragHandleState extends State<SheetDragHandle> {
  double _dragDy = 0;
  bool _dragging = false;

  static const _distanceThreshold = 18.0;
  static const _velocityThreshold = 250.0;

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (widget.onDragEnd != null) {
      widget.onDragEnd!(velocity);
      setState(() {
        _dragDy = 0;
        _dragging = false;
      });
      return;
    }
    final draggedUp =
        velocity < -_velocityThreshold || _dragDy < -_distanceThreshold;
    final draggedDown =
        velocity > _velocityThreshold || _dragDy > _distanceThreshold;
    setState(() {
      _dragDy = 0;
      _dragging = false;
    });
    if (draggedUp && !widget.expanded) {
      widget.onToggle();
    } else if (draggedDown && widget.expanded) {
      widget.onToggle();
    }
  }

  void _onDragCancel() {
    if (widget.onDragCancel != null) {
      widget.onDragCancel!();
    } else {
      widget.onDragEnd?.call(0);
    }
    setState(() {
      _dragDy = 0;
      _dragging = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final handle = Semantics(
      button: true,
      onIncrease: widget.onIncrease,
      onDecrease: widget.onDecrease,
      label:
          widget.semanticLabel ??
          (widget.expanded ? 'Collapse details' : 'Expand details'),
      child: FocusableActionDetector(
        shortcuts: {
          const SingleActivator(LogicalKeyboardKey.enter):
              const ActivateIntent(),
          const SingleActivator(LogicalKeyboardKey.space):
              const ActivateIntent(),
          if (widget.onIncrease != null)
            const SingleActivator(LogicalKeyboardKey.arrowUp): const _StepSheet(
              true,
            ),
          if (widget.onDecrease != null)
            const SingleActivator(LogicalKeyboardKey.arrowDown):
                const _StepSheet(false),
        },
        actions: {
          _StepSheet: CallbackAction<_StepSheet>(
            onInvoke: (intent) {
              (intent.up ? widget.onIncrease : widget.onDecrease)?.call();
              return null;
            },
          ),
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onToggle();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggle,
          onVerticalDragStart: (_) {
            widget.onDragStart?.call();
            setState(() {
              _dragging = true;
            });
          },
          onVerticalDragUpdate: (details) {
            widget.onDragUpdate?.call(details.delta.dy);
            if (widget.onDragUpdate == null) {
              setState(() => _dragDy += details.delta.dy);
            }
          },
          onVerticalDragEnd: _onDragEnd,
          onVerticalDragCancel: _onDragCancel,
          child: Center(
            child: AnimatedContainer(
              duration: _dragging || MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : AppMotion.button,
              curve: Curves.easeOut,
              width: _dragging ? 44 : 36,
              height: 4,
              decoration: BoxDecoration(
                color: _dragging
                    ? AppColors.borderStrong
                    : Theme.of(context).bottomSheetTheme.dragHandleColor ??
                          AppColors.disabledFill,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );

    return SizedBox(
      width: double.infinity,
      height: AppSizes.minTapTarget,
      child: widget.trailing == null
          ? handle
          : Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(child: handle),
                Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox.square(
                    dimension: AppSizes.minTapTarget,
                    child: widget.trailing,
                  ),
                ),
              ],
            ),
    );
  }
}

class _StepSheet extends Intent {
  const _StepSheet(this.up);
  final bool up;
}
