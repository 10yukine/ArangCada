import 'dart:io';

import 'package:arangcada/app/text_size.dart';
import 'package:arangcada/data/repositories/sign_in_attempts.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory folder;
  late Box<String> box;
  var now = DateTime(2026, 12, 26, 20);
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('attempts');
    Hive.init(folder.path);
    box = await Hive.openBox<String>('attempts');
    now = DateTime(2026, 12, 26, 20);
  });
  tearDown(() async {
    await Hive.close();
    await folder.delete(recursive: true);
  });

  test('the fifth wrong password starts a wait that survives a restart', () {
    SignInAttempts open() => SignInAttempts(box, now: () => now);
    expect([for (var i = 0; i < 4; i++) open().recordFailure()], [4, 3, 2, 1]);
    expect(open().waitLeft, isNull);
    expect(open().recordFailure(), 0);
    expect(open().waitLeft, SignInAttempts.wait);
    now = now.add(const Duration(minutes: 14, seconds: 59));
    expect(open().waitLeft, const Duration(seconds: 1));
    now = now.add(const Duration(seconds: 1));
    expect(open().waitLeft, isNull);
    expect(open().recordFailure(), 4, reason: 'the count starts over');
  });

  test('signing in clears the count', () {
    final attempts = SignInAttempts(box, now: () => now)
      ..recordFailure()
      ..recordFailure()
      ..clear();
    expect(attempts.recordFailure(), 4);
  });

  test(
    'saved text-size names keep their meaning across upgrades and choice survives reopening',
    () async {
      final preferences = await Hive.openBox<String>('arangcada_demo');
      for (final choice in [
        TextSize.normal,
        TextSize.large,
        TextSize.extraLarge,
      ]) {
        await preferences.put('text_size', choice.name);
        final reopened = ProviderContainer();
        expect(reopened.read(textSizeProvider), choice);
        reopened.dispose();
      }
      final picker = ProviderContainer();
      picker.read(textSizeProvider.notifier).choose(TextSize.regularPlus);
      expect(picker.read(textSizeProvider), TextSize.regularPlus);
      await preferences.flush();
      picker.dispose();
      await preferences.close();
      await Hive.openBox<String>('arangcada_demo');
      final reopened = ProviderContainer();
      expect(reopened.read(textSizeProvider), TextSize.regularPlus);
      reopened.dispose();
    },
  );

  test('text size takes the larger of the phone and the app', () {
    double size(TextSize choice, double phone) =>
        choice.applyTo(TextScaler.linear(phone)).scale(10);
    expect(size(TextSize.normal, 1), 10);
    expect(size(TextSize.extraLarge, 1), 13);
    expect(size(TextSize.regularPlus, 1), closeTo(10.8, 0.0001));
    expect(size(TextSize.large, 1), closeTo(11.5, 0.0001));
    expect(size(TextSize.regularPlus, 1.2), 12);
    final nonlinear = TextSize.large.applyTo(const _NonlinearTextScaler());
    expect(nonlinear.scale(10), 13);
    expect(nonlinear.scale(24), closeTo(27.6, 0.0001));
    expect(size(TextSize.large, 1.3), 13);
    // The app preference is still 130%, but must not reduce the larger
    // system preference. Very large external values are bounded at 200%.
    expect(size(TextSize.extraLarge, 2), 20);
    expect(size(TextSize.normal, 2), 20);
    expect(size(TextSize.regularPlus, 3), 20);
    expect(size(TextSize.normal, .5), 9);
    final largeNonlinear = TextSize.extraLarge.applyTo(
      const _LargeNonlinearTextScaler(),
    );
    expect(largeNonlinear.scale(10), 20);
    expect(largeNonlinear.scale(24), closeTo(38.4, 0.0001));
  });
}

class _NonlinearTextScaler extends TextScaler {
  const _NonlinearTextScaler();
  @override
  double scale(double fontSize) => fontSize * (fontSize < 16 ? 1.3 : 1.0);
  @override
  double get textScaleFactor => 1.0;
}

class _LargeNonlinearTextScaler extends TextScaler {
  const _LargeNonlinearTextScaler();
  @override
  double scale(double fontSize) => fontSize * (fontSize < 16 ? 2.2 : 1.6);
  @override
  double get textScaleFactor => 2.2;
}
