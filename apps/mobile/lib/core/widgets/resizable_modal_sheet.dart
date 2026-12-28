import 'package:flutter/material.dart';

import 'sheet_boundary.dart';
import 'sheet_drag_handle.dart';

/// A modal with three reachable sizes. The sheet owns the vertical scroll
/// position: a swipe first grows the panel, then scrolls the content, and
/// reverses that handoff at the top. Business actions still return via the
/// original Navigator and are never invoked by resizing or dismissal.
Future<T?> showResizableSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double resting = .65,
  double minimum = .32,
  bool fillBody = false,
  Color? backgroundColor,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  enableDrag: false, // One recognizer per gesture, not a competing route drag.
  showDragHandle: false,
  backgroundColor: Colors.transparent,
  elevation: 0,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: (sheetContext) => ResizableSheetPanel(
    decoration: ShapeDecoration(
      color:
          backgroundColor ??
          Theme.of(sheetContext).bottomSheetTheme.modalBackgroundColor ??
          Theme.of(sheetContext).bottomSheetTheme.backgroundColor ??
          Theme.of(sheetContext).colorScheme.surfaceContainerLow,
      shape:
          Theme.of(sheetContext).bottomSheetTheme.shape ??
          const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
    ),
    resting: resting,
    minimum: minimum,
    fillBody: fillBody,
    dismissible: true,
    builder: builder,
  ),
);

/// Shared sizing and scroll ownership for a modal or a persistent ride panel.
/// [dismissible] must be explicit; a persistent map can never pop its screen.
/// [fillBody] reserves a bounded viewport for a zoomable document and its
/// footer. Ordinary forms take their full content extent in the outer scroller.
class ResizableSheetPanel extends StatefulWidget {
  const ResizableSheetPanel({
    required this.resting,
    required this.minimum,
    this.fillBody = false,
    this.decoration,
    required this.dismissible,
    this.tapRestToMin = false,
    this.footer,
    required this.builder,
    super.key,
  }) : assert(minimum > 0 && minimum < resting && resting < .96);
  final double resting;
  final double minimum;
  final bool fillBody;
  final Decoration? decoration;
  final bool dismissible;
  final bool tapRestToMin;

  /// Optional action that must stay reachable at every panel size, outside
  /// the scrolling details. Ordinary modal sheets leave this unset.
  final Widget? footer;
  final WidgetBuilder builder;

  @override
  State<ResizableSheetPanel> createState() => _ResizableSheetPanelState();
}

class _ResizableSheetPanelState extends State<ResizableSheetPanel> {
  final _sheet = DraggableScrollableController();
  static const _maximum = .96;
  static const _threshold = 52.0;
  double _pull = 0;
  double _edge = 0;
  final _boundary = SheetBoundary();
  bool _closing = false;

  @override
  void dispose() {
    _boundary.dispose();
    _sheet.dispose();
    super.dispose();
  }

  void _close() {
    if (!widget.dismissible ||
        _closing ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _closing = true;
    Navigator.pop(context);
  }

  List<double> get _stops => [widget.minimum, widget.resting, _maximum];

  void _settle(double velocity) {
    if (!_sheet.isAttached || _closing) return;
    _boundary.settle();
    final current = _sheet.size;
    if (widget.dismissible &&
        (_pull >= _threshold || (_pull > 12 && velocity > 700))) {
      _close();
      return;
    }
    final nearest = _stops.reduce(
      (a, b) => (current - a).abs() <= (current - b).abs() ? a : b,
    );
    final target = velocity.abs() < 360
        ? nearest
        : velocity < 0
        ? _stops.firstWhere((s) => s > current + .015, orElse: () => _maximum)
        : _stops.lastWhere(
            (s) => s < current - .015,
            orElse: () => widget.minimum,
          );
    _move(target);
  }

  void _move(double size) {
    if (!_sheet.isAttached) return;
    _pull = 0;
    _boundary.settle();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheet.jumpTo(size);
    } else {
      _sheet.animateTo(
        size,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: DraggableScrollableSheet(
          controller: _sheet,
          expand: false,
          initialChildSize: widget.resting,
          minChildSize: widget.minimum,
          maxChildSize: _maximum,
          snap: true,
          snapSizes: [widget.resting],
          snapAnimationDuration: reduced
              ? const Duration(microseconds: 1)
              : const Duration(milliseconds: 180),
          shouldCloseOnMinExtent: false,
          builder: (context, scroll) => ElasticSheetSurface(
            boundary: _boundary,
            child: DecoratedBox(
              decoration: widget.decoration ?? const BoxDecoration(),
              child: Material(
                type: MaterialType.transparency,
                child: SafeArea(
                  top: false,
                  child: Column(
                    children: [
                      ListenableBuilder(
                        listenable: _sheet,
                        builder: (_, _) {
                          final size = _sheet.isAttached
                              ? _sheet.size
                              : widget.resting;
                          final full =
                              size >=
                              (widget.tapRestToMin
                                      ? widget.resting
                                      : _maximum) -
                                  .01;
                          return SheetDragHandle(
                            expanded: full,
                            onIncrease: size >= _maximum - .01
                                ? null
                                : () => _move(
                                    _stops.firstWhere(
                                      (s) => s > size + .01,
                                      orElse: () => _maximum,
                                    ),
                                  ),
                            onDecrease: size <= widget.minimum + .01
                                ? null
                                : () => _move(
                                    _stops.lastWhere(
                                      (s) => s < size - .01,
                                      orElse: () => widget.minimum,
                                    ),
                                  ),
                            onToggle: () =>
                                _move(full ? widget.minimum : _maximum),
                            onDragStart: () {
                              _pull = _edge = 0;
                              if (_sheet.isAttached) _sheet.jumpTo(_sheet.size);
                            },
                            onDragUpdate: (dy) {
                              if (!_sheet.isAttached) return;
                              // Preserve excess travel; reversing the finger releases
                              // the rubber band before lifting the sheet again.
                              final raw = _sheet.pixels - dy - _edge;
                              final min = _sheet.sizeToPixels(widget.minimum);
                              _edge =
                                  (raw.clamp(
                                            min,
                                            _sheet.sizeToPixels(_maximum),
                                          ) -
                                          raw)
                                      .clamp(-200.0, 200.0);
                              _pull = _edge.clamp(0.0, 200.0);
                              _boundary.pull(_edge);
                              _sheet.jumpTo(
                                _sheet
                                    .pixelsToSize(raw)
                                    .clamp(widget.minimum, _maximum),
                              );
                            },
                            onDragEnd: _settle,
                            onDragCancel: () {
                              _pull = 0;
                              _settle(0);
                            },
                          );
                        },
                      ),
                      Expanded(
                        child: Listener(
                          onPointerDown: (_) => _pull = 0,
                          onPointerUp: (_) {
                            _boundary.settle();
                            if (_pull >= _threshold) _close();
                            _pull = 0;
                          },
                          onPointerCancel: (_) {
                            _pull = 0;
                            _boundary.settle();
                          },
                          child: NotificationListener<ScrollNotification>(
                            onNotification: (n) {
                              if (n.depth != 0 || !_sheet.isAttached) {
                                return false;
                              }
                              if (n is OverscrollNotification &&
                                  n.dragDetails != null &&
                                  n.overscroll < 0 &&
                                  _sheet.size <= widget.minimum + .001) {
                                _pull -= n.overscroll;
                                _boundary.pull(_pull);
                              } else if (n is ScrollUpdateNotification &&
                                  (n.scrollDelta ?? 0) > 0) {
                                _pull = 0;
                                _boundary.settle();
                              }
                              return false;
                            },
                            child: LayoutBuilder(
                              builder: (context, bounds) =>
                                  SingleChildScrollView(
                                    controller: scroll,
                                    physics:
                                        const AlwaysScrollableScrollPhysics(
                                          parent: ClampingScrollPhysics(),
                                        ),
                                    child: widget.fillBody
                                        ? SizedBox(
                                            height: bounds.maxHeight,
                                            child: Builder(
                                              builder: widget.builder,
                                            ),
                                          )
                                        : Builder(builder: widget.builder),
                                  ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.footer != null) widget.footer!,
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
