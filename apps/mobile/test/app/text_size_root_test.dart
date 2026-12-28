import 'package:arangcada/app/app.dart';
import 'package:arangcada/app/text_size.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'root app respects 200% system text without replacing saved slider choice',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(const ProviderScope(child: ArangCadaApp()));
      await tester.pumpAndSettle();

      final login = find.text('Log In');
      expect(login, findsOneWidget);
      double textAt16() =>
          MediaQuery.textScalerOf(tester.element(login)).scale(16);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ArangCadaApp)),
      );

      expect(container.read(textSizeProvider), TextSize.normal);
      expect(textAt16(), closeTo(32, .0001));
      await tester.ensureVisible(login);
      await tester.pumpAndSettle();
      expect(login.hitTestable(), findsOneWidget);

      container.read(textSizeProvider.notifier).choose(TextSize.extraLarge);
      await tester.pumpAndSettle();
      expect(textAt16(), closeTo(32, .0001));
      expect(container.read(textSizeProvider), TextSize.extraLarge);

      // Returning the OS to its normal size restores the selected app floor.
      tester.platformDispatcher.textScaleFactorTestValue = 1.0;
      await tester.pumpAndSettle();
      expect(textAt16(), closeTo(20.8, .0001));
      expect(container.read(textSizeProvider), TextSize.extraLarge);

      container.read(textSizeProvider.notifier).choose(TextSize.regularPlus);
      await tester.pumpAndSettle();
      expect(textAt16(), closeTo(17.28, .0001));
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      await tester.pumpAndSettle();
      expect(textAt16(), closeTo(25.6, .0001));
      expect(container.read(textSizeProvider), TextSize.regularPlus);
      expect(tester.takeException(), isNull);
    },
  );
}
