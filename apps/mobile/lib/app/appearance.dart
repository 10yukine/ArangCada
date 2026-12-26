import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

/// Light unless the person picks something else in Settings.
enum Appearance {
  light('Light'),
  dark('Dark'),
  phone('Phone setting');

  const Appearance(this.label);
  final String label;

  bool isDark(Brightness phone) => switch (this) {
    Appearance.light => false,
    Appearance.dark => true,
    Appearance.phone => phone == Brightness.dark,
  };
}

final appearanceProvider = NotifierProvider<AppearanceController, Appearance>(
  AppearanceController.new,
);

class AppearanceController extends Notifier<Appearance> {
  static const _key = 'appearance';
  Box<String>? get _box => Hive.isBoxOpen('arangcada_demo')
      ? Hive.box<String>('arangcada_demo')
      : null;

  @override
  Appearance build() =>
      Appearance.values.asNameMap()[_box?.get(_key)] ?? Appearance.light;

  void choose(Appearance appearance) {
    state = appearance;
    _box?.put(_key, appearance.name);
  }
}
