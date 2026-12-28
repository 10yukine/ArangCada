import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

/// The four in-app text-size floors; these are separate from the phone's
/// accessibility font scaling, which can increase text further.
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
    // Keep the established lower bound and selected in-app floor for each
    // font size. Do not flatten the platform's non-linear scaling. System
    // preferences may enlarge text further, up to the tested 200% bound.
    return phone.clamp(
      minScaleFactor: this == normal ? 0.9 : scale,
      maxScaleFactor: 2.0,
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
