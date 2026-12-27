import 'dart:math';

import 'package:arangcada/app/app.dart';
import 'package:arangcada/app/appearance.dart';
import 'package:arangcada/app/theme/app_colors.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

void main() {
  tearDown(() => AppColors.dark = false);

  // What the app writes on what: 4.5 is the least for text people must read.
  for (final dark in [false, true]) {
    test('${dark ? 'dark' : 'light'} text can be read', () {
      AppColors.dark = dark;
      final grounds = {
        'surface': AppColors.surface,
        'screen': AppColors.screenBackground,
        'input': AppColors.inputFill,
      };
      final texts = {
        'ink': AppColors.ink,
        'secondary': AppColors.textSecondary,
        'muted': AppColors.textMuted,
        'row': AppColors.textRow,
        'label': AppColors.label,
        'primary': AppColors.primary,
        'danger': AppColors.danger,
        'dangerDark': AppColors.dangerDark,
        'green': AppColors.green,
      };
      final pairs = {
        for (final ground in grounds.entries)
          for (final text in texts.entries)
            '${text.key} on ${ground.key}': (text.value, ground.value),
        'button': (AppColors.onPrimary, AppColors.primary),
        'pressed button': (AppColors.onPrimary, AppColors.primaryPressed),
        'SOS': (AppColors.onDanger, AppColors.danger),
        'chip': (AppColors.primaryText, AppColors.primaryFill),
        'amber': (AppColors.amberText, AppColors.amberFill),
        'green chip': (AppColors.greenDark, AppColors.greenFill),
        'danger chip': (AppColors.dangerDark, AppColors.dangerFill),
      };
      final faint = {
        for (final MapEntry(:key, value: (text, ground)) in pairs.entries)
          if (_contrast(text, ground) < 4.5)
            key: _contrast(text, ground).toStringAsFixed(2),
      };
      expect(faint, isEmpty);
    });
  }

  test('dark Material surfaces retain a visible tonal order', () {
    AppColors.dark = true;
    final scheme = AppTheme.current.colorScheme;
    final levels = [
      scheme.surfaceContainerLowest,
      scheme.surfaceContainerLow,
      scheme.surfaceContainer,
      scheme.surfaceContainerHigh,
      scheme.surfaceContainerHighest,
    ];
    for (var i = 1; i < levels.length; i++) {
      expect(
        levels[i].computeLuminance(),
        greaterThan(levels[i - 1].computeLuminance()),
        reason: 'Surface level $i must lift away from the one beneath it',
      );
    }
    for (final ground in [...levels, scheme.surface, scheme.surfaceBright]) {
      for (final foreground in [
        scheme.onSurface,
        scheme.onSurfaceVariant,
        AppColors.textMuted,
        scheme.primary,
      ]) {
        expect(_contrast(foreground, ground), greaterThanOrEqualTo(4.5));
      }
    }
    for (final pair in [
      (scheme.onPrimaryContainer, scheme.primaryContainer),
      (scheme.onSecondaryContainer, scheme.secondaryContainer),
      (scheme.onErrorContainer, scheme.errorContainer),
      (scheme.onTertiaryContainer, scheme.tertiaryContainer),
      (scheme.onInverseSurface, scheme.inverseSurface),
      (scheme.inversePrimary, scheme.inverseSurface),
    ]) {
      expect(_contrast(pair.$1, pair.$2), greaterThanOrEqualTo(4.5));
    }
  });

  test(
    'dark field edge and sheet grip identify controls without bright cards',
    () {
      AppColors.dark = true;
      final theme = AppTheme.current;
      final field = theme.inputDecorationTheme.enabledBorder!.borderSide.color;
      for (final ground in [AppColors.inputFill, AppColors.surface]) {
        expect(_contrast(field, ground), greaterThanOrEqualTo(3));
      }
      final sheet = theme.bottomSheetTheme;
      expect(
        _contrast(sheet.dragHandleColor!, sheet.backgroundColor!),
        greaterThanOrEqualTo(3),
      );
      expect(
        _contrast(AppColors.border, AppColors.surface),
        lessThan(_contrast(field, AppColors.surface)),
      );
    },
  );

  testWidgets('choosing Dark repaints the screen that is open', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: ArangCadaApp()));
    await tester.pump();
    final app = tester.element(find.byType(ArangCadaApp));
    final container = ProviderScope.containerOf(app);
    ThemeData theme() => Theme.of(tester.element(find.byType(Navigator).first));
    expect(theme().brightness, Brightness.light);

    container.read(appearanceProvider.notifier).choose(Appearance.dark);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(theme().brightness, Brightness.dark);
    expect(theme().scaffoldBackgroundColor, AppColors.screenBackground);
    expect(AppColors.screenBackground.computeLuminance(), lessThan(0.05));

    // Following the phone: it is light here, then the phone turns dark.
    container.read(appearanceProvider.notifier).choose(Appearance.phone);
    await tester.pump();
    expect(AppColors.dark, isFalse);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pump();
    expect(AppColors.dark, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
