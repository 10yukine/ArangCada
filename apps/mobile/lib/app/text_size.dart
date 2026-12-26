import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

/// How large the app's text is, on top of the phone's own setting. The largest
/// is the most every screen has been checked to fit.
enum TextSize {
  normal('Normal', 1),
  large('Large', 1.15),
  extraLarge('Extra large', 1.3);

  const TextSize(this.label, this.scale);
  final String label;
  final double scale;

  /// The larger of the phone's setting and this one, within what fits.
  TextScaler applyTo(TextScaler phone) {
    final fitted = phone.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.3);
    return this == normal || fitted.scale(16) >= 16 * scale
        ? fitted
        : TextScaler.linear(scale);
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
