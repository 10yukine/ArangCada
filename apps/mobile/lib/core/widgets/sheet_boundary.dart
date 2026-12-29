import 'package:flutter/material.dart';

/// Only the few pixels outside a detent are elastic. Motion inside the range
/// remains one-to-one; neither a rebuild of the contents nor a second gesture
/// recognizer is needed to paint the edge response.
class SheetBoundary extends ChangeNotifier {
  double offset = 0;
  bool dragging = false;

  void pull(double excess) {
    final next = 12 * excess / (36 + excess.abs());
    if (offset == next) return;
    dragging = true;
    offset = next;
    notifyListeners();
  }

  void settle() {
    if (offset == 0) return;
    dragging = false;
    offset = 0;
    notifyListeners();
  }
}

class ElasticSheetSurface extends StatelessWidget {
  const ElasticSheetSurface({
    required this.boundary,
    required this.child,
    this.shrinkWrap = false,
    super.key,
  });
  final SheetBoundary boundary;
  final Widget child;
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (!box.hasBoundedHeight ||
          box.maxHeight <= 0 ||
          MediaQuery.disableAnimationsOf(context)) {
        return child;
      }
      return ListenableBuilder(
        listenable: boundary,
        child: child,
        builder: (_, content) => AnimatedContainer(
          alignment: shrinkWrap ? null : Alignment.bottomCenter,
          transformAlignment: Alignment.bottomCenter,
          transform: Matrix4.diagonal3Values(
            1,
            (1 - boundary.offset / box.maxHeight).clamp(.90, 1.08),
            1,
          ),
          curve: Curves.easeOutCubic,
          duration: boundary.dragging
              ? Duration.zero
              : const Duration(milliseconds: 150),
          child: content,
        ),
      );
    },
  );
}
