import 'package:arangcada/app/theme/app_colors.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    test(
      'toast remains legible even over a black or white map (dark: $dark)',
      () {
        final original = AppColors.dark;
        addTearDown(() => AppColors.dark = original);
        AppColors.dark = dark;
        final theme = AppTheme.current.snackBarTheme;
        expect(theme.behavior, SnackBarBehavior.floating);
        final fill = theme.backgroundColor!;
        expect(fill.a, lessThan(1));
        expect(fill.a, greaterThan(0.8));
        for (final backdrop in [Colors.white, Colors.black]) {
          final bg = Color.alphaBlend(fill, backdrop).computeLuminance();
          for (final color in [
            theme.contentTextStyle!.color!,
            theme.actionTextColor!,
          ]) {
            final fg = color.computeLuminance();
            final contrast = fg > bg
                ? (fg + .05) / (bg + .05)
                : (bg + .05) / (fg + .05);
            expect(contrast, greaterThanOrEqualTo(4.5));
          }
        }
      },
    );
  }

  testWidgets(
    'a notice does not intercept a modal sheet or dismiss its route',
    (tester) async {
      final messenger = GlobalKey<ScaffoldMessengerState>();
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: messenger,
          theme: AppTheme.current,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  child: const Text('Open sheet'),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (sheetContext) => SafeArea(
                      child: TextButton(
                        onPressed: () {
                          tapped = true;
                          Navigator.pop(sheetContext);
                        },
                        child: const Text('Sheet action'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      messenger.currentState!.showSnackBar(
        const SnackBar(content: Text('Earlier notice')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open sheet'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sheet action'));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
      expect(find.text('Sheet action'), findsNothing);
    },
  );

  testWidgets(
    'floating notice clears keyboard and navigation; Retry is accessible',
    (tester) async {
      final semantics = tester.ensureSemantics();

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 660);
      addTearDown(tester.view.reset);
      final messenger = GlobalKey<ScaffoldMessengerState>();
      var retried = 0;
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: messenger,
          theme: AppTheme.current,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              accessibleNavigation: true,
              textScaler: TextScaler.linear(1.5),
            ),
            child: child!,
          ),
          home: const Scaffold(
            body: TextField(),
            bottomNavigationBar: SizedBox(
              height: 64,
              child: Text('Navigation'),
            ),
          ),
        ),
      );
      messenger.currentState!.showSnackBar(
        SnackBar(
          content: const Text('Could not save. Try again.'),
          action: SnackBarAction(label: 'Retry', onPressed: () => retried++),
        ),
      );
      await tester.pumpAndSettle();
      final text = find.text('Could not save. Try again.');
      Rect surface() => tester.getRect(
        find.ancestor(of: text, matching: find.byType(Material)).first,
      );
      expect(surface().bottom, lessThanOrEqualTo(596));
      expect(surface().left, greaterThan(0));
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(surface().bottom, lessThanOrEqualTo(420));
      expect(tester.takeException(), isNull);
      expect(tester.getSemantics(find.text('Retry')).label, contains('Retry'));
      await tester.pump(const Duration(seconds: 8));
      expect(text, findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(retried, 1);
      expect(text, findsNothing);
      semantics.dispose();
    },
  );
}
