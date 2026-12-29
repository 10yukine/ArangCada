import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import 'sheet_drag_handle.dart';
import 'sheet_boundary.dart';

/// Whether the last sheet the user interacted with was open.
///
/// The ride flow moves through four screens that each carry a sheet, and a
/// commuter who drags one open has said what level of detail they want. Losing
/// that at every transition made them re-open it on the next screen, which read
/// as the app forgetting rather than as a fresh screen with its own default.
///
/// Deliberately not persisted beyond the session: it is a reading preference
/// for a journey, not a setting.
class SheetExpansionMemory {
  bool expanded = false;
}

/// A plain mutable holder rather than a reactive provider, on purpose. Nothing
/// needs to rebuild when this changes -- each sheet reads it once as it mounts
/// and writes it when it settles. A StateProvider here would add a rebuild path
/// nobody listens to.
final sheetExpansionProvider = Provider<SheetExpansionMemory>(
  (ref) => SheetExpansionMemory(),
);

/// A full-bleed background (the map) with a sheet over it that drags open to
/// full screen and takes the background away as it goes.
///
/// Every ride screen in the app was growing its own version of this. The good
/// one lived in `_ActiveTripSheetState`: a continuous 0..1 reveal driven by
/// [SheetDragHandle]'s drag callbacks, snapped on release by velocity or
/// position, honouring `MediaQuery.disableAnimations`. That logic is extracted
/// here rather than rewritten, and the screens that never had it -- the driver
/// match and approach screens, which were plain pages with an AppBar and no map
/// at all -- adopt it instead of growing a fourth variant.
///
/// The background is rebuilt by an [AnimatedBuilder] on the reveal controller,
/// not by the parent's `setState`. A drag emits a value every frame, and
/// rebuilding a whole screen (a live map among it) at that rate is the
/// difference between a sheet that tracks the finger and one that stutters.
///
/// `DraggableScrollableSheet` was considered and rejected: it requires a
/// scrollable child and runs its own gesture arena, which fights a fixed-height
/// sheet. That fight is why this codebase grew [SheetDragHandle] in the first
/// place.
class DragSheetScaffold extends ConsumerStatefulWidget {
  const DragSheetScaffold({
    required this.background,
    required this.sheetBuilder,
    this.overlay = const <Widget>[],
    this.collapsedHeight = 260,
    this.fitCollapsedContent = false,
    this.insetBackground = false,
    this.footer,
    this.aboveSheet,
    this.sheetKey,
    this.handleTrailing,
    this.handleSemanticLabel,
    super.key,
  });

  /// Painted edge to edge behind the sheet, and faded out as the sheet opens.
  final Widget background;

  /// Content below the drag handle. `expanded` lets a caller show detail only
  /// when there is room for it.
  final Widget Function(BuildContext context, bool expanded) sheetBuilder;

  /// Stacked over the background but under the sheet: back buttons, recentre
  /// controls. These fade with the background, since a control floating over a
  /// hidden map is pointing at nothing.
  final List<Widget> overlay;

  /// Height of the collapsed peek. The expanded height is always the full
  /// screen -- that uniformity is the point.
  final double collapsedHeight;

  /// Treat [collapsedHeight] as a ceiling when the peek needs less space.
  final bool fitCollapsedContent;

  /// Size a non-overlapping map to the visible area above the resting panel.
  final bool insetBackground;

  /// Pinned below the scrolling content, never scrolled off.
  ///
  /// The sheet's primary action belongs here. Putting it inside the scroll area
  /// means the one thing the screen exists for can be pushed out of reach by a
  /// long address or a large text-scale setting -- and the collapsed peek is
  /// deliberately shorter than its content, so that is the normal case rather
  /// than an edge one.
  final Widget? footer;

  /// A control that rests just above the collapsed sheet and is covered as it
  /// rises.
  ///
  /// For map controls that belong to the map rather than to the sheet -- the
  /// recentre button in particular. Placed in [overlay] it fades with the
  /// background; placed on the drag handle it looked like sheet furniture and
  /// travelled upward, leaving the screen at exactly the moment the map it
  /// recentres was being covered. Here it simply stays where it is and the
  /// sheet passes over it, which is what a control pinned to a map should do.
  final Widget? aboveSheet;

  /// Attached to the sheet's own box so a caller can measure its height.
  ///
  /// LiveMapViewController.bottomInset reads exactly this to know how much of
  /// the map is hidden, so fitRoute() can frame the route in the part still
  /// visible rather than centring it behind the sheet. Without it a "centre
  /// route" button politely centres the route underneath the panel covering it.
  final GlobalKey? sheetKey;

  final Widget? handleTrailing;
  final String? handleSemanticLabel;

  @override
  ConsumerState<DragSheetScaffold> createState() => _DragSheetScaffoldState();
}

class _DragSheetScaffoldState extends ConsumerState<DragSheetScaffold>
    with SingleTickerProviderStateMixin {
  /// Seeded from the last sheet the user touched, so dragging one open carries
  /// through the rest of the flow.
  late bool _expanded = ref.read(sheetExpansionProvider).expanded;
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: AppMotion.sheet,
    value: ref.read(sheetExpansionProvider).expanded ? 1 : 0,
  );

  // The range is measured against the available body (not display height).
  // A 50px movement then moves the actual sheet by 50px on every viewport.
  final _panelKey = GlobalKey();
  final _handleKey = GlobalKey();
  final _compactBodyKey = GlobalKey();
  final _footerKey = GlobalKey();
  double? _restingHeight;
  double _peekLimit = 0;
  double _expandedHeight = 0;
  bool _measurementPending = false;
  bool _compactPanelBuilt = false;
  bool _measuringCollapse = false;
  Duration _settleDuration = AppMotion.sheet;

  // Measure the actual compact child inside the scroll viewport, even when
  // the panel is tall or the viewport clips it. Measuring only the panel at
  // reveal == 0 gives an inherited-open sheet the wrong animation target (the
  // height ceiling) until its last frame. The handle, padded content, footer
  // and bottom safe area are exactly what the loose resting layout contains.
  // There is no second copy of the live content or pinned actions.
  void _measureRestingHeight() {
    if (!widget.fitCollapsedContent || _measurementPending || _expanded) {
      return;
    }
    _measurementPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementPending = false;
      if (!mounted || _expanded || !_compactPanelBuilt) return;
      final handle = _handleKey.currentContext?.size?.height;
      final body = _compactBodyKey.currentContext?.size?.height;
      final footer = widget.footer == null
          ? 0.0
          : _footerKey.currentContext?.size?.height;
      if (handle == null || body == null || footer == null) return;
      final height =
          handle + body + footer + MediaQuery.paddingOf(context).bottom;
      if (height == _restingHeight && !_measuringCollapse) return;

      final oldRest = (_restingHeight ?? _peekLimit).clamp(0.0, _peekLimit);
      final newRest = height.clamp(0.0, _peekLimit);
      final reveal = _reveal.value;
      final visualHeight = lerpDouble(oldRest, _expandedHeight, reveal)!;
      final newExtent = _expandedHeight - newRest;
      final wasMeasuringCollapse = _measuringCollapse;
      final wasSettling = _reveal.isAnimating;
      final remaining = wasSettling
          ? _settleDuration - (_reveal.lastElapsedDuration ?? Duration.zero)
          : AppMotion.sheet;
      setState(() {
        _restingHeight = height;
        _measuringCollapse = false;
      });
      _dragExtent = newExtent;

      // A drag can release part-way down before the compact child is laid
      // out. Rebase the reveal on the visible height at that instant, then
      // spend the rest of the settle on the corrected range. In particular,
      // changing the detent must not move the sheet underneath the finger
      // or jump it at gesture release. A genuinely resting sheet still fits
      // its contents immediately; reduced-motion updates remain immediate.
      if (oldRest == newRest ||
          (reveal == 0 && !wasMeasuringCollapse) ||
          newExtent <= 0 ||
          MediaQuery.disableAnimationsOf(context)) {
        return;
      }
      final rebased = ((visualHeight - newRest) / newExtent)
          .clamp(0.0, 1.0)
          .toDouble();
      if (rebased == reveal) return;
      _reveal.value = rebased;
      if (wasSettling || (wasMeasuringCollapse && reveal == 0)) {
        if (remaining <= Duration.zero) {
          _reveal.value = 0;
        } else {
          _settleDuration = remaining;
          _reveal.animateTo(0, duration: remaining, curve: Curves.easeOutCubic);
        }
      }
    });
  }

  double _dragExtent = 0;
  double _edge = 0;
  final _boundary = SheetBoundary();

  /// Above this, a flick decides the direction regardless of where the sheet
  /// happens to be sitting. Below it, position decides.
  static const _velocityThreshold = 250.0;

  @override
  void dispose() {
    _boundary.dispose();
    _reveal.dispose();
    super.dispose();
  }

  void _setExpanded(bool expanded) {
    _boundary.settle();
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (mounted) {
      setState(() {
        // The compact child has not been laid out during an expanded drag.
        // Retain the previous detent for its first layout, even if the drag
        // reached reveal 0, before settling to the measured compact height.
        _measuringCollapse =
            widget.fitCollapsedContent &&
            _expanded &&
            !expanded &&
            !reduceMotion;
        _expanded = expanded;
      });
    }
    // Written on every settle, including the end of a drag, so the next screen
    // opens the way this one was left.
    ref.read(sheetExpansionProvider).expanded = expanded;
    _settleDuration = AppMotion.sheet;
    if (reduceMotion) {
      _reveal.value = expanded ? 1 : 0;
    } else {
      _reveal.animateTo(
        expanded ? 1 : 0,
        duration: AppMotion.sheet,
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// Tracks the finger directly. Dragging up is a negative dy, which raises
  /// the reveal.
  void _drag(double dy) {
    if (_dragExtent <= 0) return;
    final raw = _reveal.value * _dragExtent - dy - _edge;
    final bounded = raw.clamp(0.0, _dragExtent);
    _edge = (bounded - raw).clamp(-200.0, 200.0);
    _boundary.pull(_edge);
    _reveal.value = bounded / _dragExtent;
  }

  void _endDrag(double velocity) {
    _edge = 0;
    final expand =
        velocity < -_velocityThreshold ||
        (velocity.abs() <= _velocityThreshold && _reveal.value >= 0.5);
    _setExpanded(expand);
  }

  /// Expanded only: a pull past the top of the body drags the sheet down, and
  /// letting go settles it like a handle drag would.
  bool _onBodyScroll(ScrollNotification notification) {
    if (!_expanded) return false;
    if (notification is OverscrollNotification &&
        notification.overscroll < 0 &&
        notification.dragDetails != null) {
      _drag(-notification.overscroll);
    } else if (notification is ScrollEndNotification && _reveal.value < 1) {
      _endDrag(notification.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;

    // Sized against the box this widget actually occupies, never against the
    // display. The ride screens render inside the commuter shell, whose bottom
    // tab bar makes the body shorter than the screen -- expanding to
    // MediaQuery.size.height overshot by exactly that difference, pushing the
    // drag handle off the top edge and leaving no way to drag the sheet back
    // down. A sheet that cannot be closed is worse than one that never opened.
    return LayoutBuilder(
      builder: (context, constraints) {
        final expandedHeight = constraints.maxHeight;
        // A caller's peek height must not exceed the space available either,
        // or the collapsed sheet is already overshooting before anyone drags.
        final peekLimit = widget.collapsedHeight > expandedHeight
            ? expandedHeight
            : widget.collapsedHeight;

        final collapsedHeight = widget.fitCollapsedContent
            ? (_restingHeight ?? peekLimit).clamp(0.0, peekLimit)
            : peekLimit;
        _peekLimit = peekLimit;
        _expandedHeight = expandedHeight;
        _dragExtent = expandedHeight - collapsedHeight;
        return Stack(
          children: [
            // Background and overlay share one builder: they belong to the same
            // layer conceptually, and fading them together avoids a recentre
            // button hovering over an empty white sheet.
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _reveal,
                builder: (context, child) {
                  // Cleared a little before the sheet physically covers it, so the
                  // map reads as being put away rather than merely occluded.
                  final opacity =
                      (1 - Curves.easeIn.transform(_reveal.value) * 1.3).clamp(
                        0.0,
                        1.0,
                      );
                  // Opacity at zero skips painting. Keep the map subtree alive:
                  // covering it should not lose the live camera or subscriptions.
                  return IgnorePointer(
                    ignoring: opacity == 0,
                    child: TickerMode(
                      enabled: opacity != 0,
                      child: Opacity(opacity: opacity, child: child),
                    ),
                  );
                },
                child: Stack(
                  children: [
                    Positioned.fill(
                      bottom: widget.insetBackground ? collapsedHeight : 0,
                      child: widget.background,
                    ),
                    ...widget.overlay,
                  ],
                ),
              ),
            ),
            if (widget.aboveSheet != null)
              Positioned(
                right: 14,
                bottom: collapsedHeight + AppSpacing.xs,
                child: widget.aboveSheet!,
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedBuilder(
                animation: _reveal,
                builder: (context, child) {
                  final height = lerpDouble(
                    collapsedHeight,
                    expandedHeight,
                    _reveal.value,
                  )!;
                  final fitting =
                      widget.fitCollapsedContent &&
                      !_expanded &&
                      !_measuringCollapse &&
                      _reveal.value == 0;
                  _measureRestingHeight();
                  return ConstrainedBox(
                    key: widget.sheetKey ?? _panelKey,
                    constraints: fitting
                        ? BoxConstraints(maxHeight: peekLimit)
                        : BoxConstraints.tightFor(height: height),
                    child: ElasticSheetSurface(
                      boundary: _boundary,
                      shrinkWrap: widget.fitCollapsedContent,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          // The corners flatten as the sheet becomes the screen. A
                          // rounded top against the status bar reads as a sheet that
                          // failed to finish opening.
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(
                              AppRadii.sheet * (1 - _reveal.value),
                            ),
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: AppColors.shadowLight,
                              blurRadius: 10,
                              offset: Offset(0, -4),
                            ),
                          ],
                        ),
                        child: Padding(
                          // Earns its status-bar padding on the way up, so text
                          // never slides under the clock.
                          padding: EdgeInsets.only(
                            top: topInset * _reveal.value,
                          ),
                          child: child,
                        ),
                      ),
                    ),
                  );
                },
                child: _buildPanel(context),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPanel(BuildContext context) {
    // The map and scroll contents stay mounted while the sheet moves.
    _compactPanelBuilt = !_expanded;
    const bodyPadding = EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.xs,
      AppSpacing.lg,
      AppSpacing.md,
    );
    final content = widget.sheetBuilder(context, _expanded);
    final body = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _expanded
          ? null
          : (_) {
              _edge = 0;
              _reveal.stop();
            },
      onVerticalDragCancel: _expanded ? null : () => _endDrag(0),
      onVerticalDragUpdate: _expanded
          ? null
          : (details) => _drag(details.delta.dy),
      onVerticalDragEnd: _expanded
          ? null
          : (details) => _endDrag(details.primaryVelocity ?? 0),
      child: NotificationListener<ScrollNotification>(
        onNotification: _onBodyScroll,
        child: SingleChildScrollView(
          // Collapsed, the body hands every drag to the
          // sheet; expanded, it always accepts one so a
          // pull at the top can reach _onBodyScroll even
          // when the content fits.
          physics: _expanded
              ? const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                )
              : const NeverScrollableScrollPhysics(),
          padding: widget.fitCollapsedContent ? null : bodyPadding,
          child: widget.fitCollapsedContent
              ? SizeChangedLayoutNotifier(
                  child: Padding(
                    key: _compactBodyKey,
                    padding: bodyPadding,
                    child: content,
                  ),
                )
              : content,
        ),
      ),
    );
    final handle = SheetDragHandle(
      key: widget.fitCollapsedContent ? _handleKey : null,
      expanded: _expanded,
      onToggle: () => _setExpanded(!_expanded),
      onDragStart: () {
        _edge = 0;
        _reveal.stop();
      },
      onDragUpdate: _drag,
      onDragEnd: _endDrag,
      trailing: widget.handleTrailing,
      semanticLabel: widget.handleSemanticLabel,
    );
    final footer = widget.footer == null
        ? null
        : Padding(
            key: widget.fitCollapsedContent ? _footerKey : null,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: widget.footer,
          );
    final panel = SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, bounds) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            handle,
            // At rest use the body's own height. During movement and when
            // expanded, occupy every pixel above the pinned footer. A fixed
            // peek is always tight, even if the elastic surface lays out its
            // aligned child with loose height constraints.
            Flexible(
              fit: !widget.fitCollapsedContent || bounds.hasTightHeight
                  ? FlexFit.tight
                  : FlexFit.loose,
              child: body,
            ),
            if (footer != null)
              widget.fitCollapsedContent
                  ? SizeChangedLayoutNotifier(child: footer)
                  : footer,
          ],
        ),
      ),
    );
    if (!widget.fitCollapsedContent) return panel;
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _measureRestingHeight();
        return false;
      },
      child: SizeChangedLayoutNotifier(child: panel),
    );
  }
}
