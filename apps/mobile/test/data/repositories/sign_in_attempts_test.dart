import 'dart:io';

import 'package:arangcada/app/text_size.dart';
import 'package:arangcada/data/repositories/sign_in_attempts.dart';
import 'package:flutter/widgets.dart';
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

  test('text size takes the larger of the phone and the app', () {
    double size(TextSize choice, double phone) =>
        choice.applyTo(TextScaler.linear(phone)).scale(10);
    expect(size(TextSize.normal, 1), 10);
    expect(size(TextSize.extraLarge, 1), 13);
    expect(size(TextSize.large, 1.3), 13);
    expect(size(TextSize.extraLarge, 2), 13, reason: 'the most that fits');
  });
}
