import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

/// How large the app's text is, on top of the phone's own setting. The largest
/// is the most every screen has been checked to fit.
enum TextSize {
  normal('Regular', 1),
  regularPlus('Regular +', 1.08),
  large('Regular ++', 1.15),
  extraLarge('Regular +++', 1.3);

  const TextSize(this.label, this.scale);
  final String label;
  final double scale;

  /// The larger of the phone's setting and this one, within what fits.
  TextScaler applyTo(TextScaler phone) {
    // Keep the established system bounds and apply the selected minimum to
    // each font size, preserving Android's non-linear accessibility scaling.
    return phone.clamp(
      minScaleFactor: this == normal ? 0.9 : scale,
      maxScaleFactor: 1.3,
    );
  }
}

final textSizeProvider = NotifierProvider<TextSizeController, TextSize>(
  TextSizeController.new,
);

class TextSizeController extends Notifier<TextSize> {
  static const _key = 'text_size';
  Box<String>? get _box => Hive.isBoxOpen('arangcada_demo')
      ? Hive.box<String>('arangcada_demo')
      : null;

  @override
  TextSize build() =>
      TextSize.values.asNameMap()[_box?.get(_key)] ?? TextSize.normal;

  void choose(TextSize size) {
    state = size;
    _box?.put(_key, size.name);
  }
}
