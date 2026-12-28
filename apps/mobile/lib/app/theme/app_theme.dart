import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'app_dimensions.dart';
import 'app_typography.dart';

abstract final class AppTheme {
  /// In the colors AppColors holds at this moment, light or dark.
  static ThemeData get current {
    final colorScheme = AppColors.dark
        ? _nightScheme()
        : ColorScheme.light(
            primary: AppColors.primary,
            onPrimary: AppColors.onPrimary,
            primaryContainer: AppColors.primaryFill,
            onPrimaryContainer: AppColors.primaryText,
            secondary: AppColors.sky,
            onSecondary: AppColors.onPrimary,
            surface: AppColors.surface,
            onSurface: AppColors.ink,
            error: AppColors.danger,
            onError: AppColors.onDanger,
            outline: AppColors.borderStrong,
            outlineVariant: AppColors.border,
          );

    final textTheme = TextTheme(
      displaySmall: AppTypography.display,
      headlineSmall: AppTypography.displaySm,
      titleLarge: AppTypography.h2,
      titleMedium: AppTypography.h2,
      bodyLarge: AppTypography.body,
      bodyMedium: AppTypography.bodySm,
      labelLarge: AppTypography.label,
      bodySmall: AppTypography.caption,
      labelSmall: AppTypography.badge,
    );

    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.pill),
    );
    const buttonText = TextStyle(
      fontFamily: 'Fredoka',
      fontSize: 16,
      fontWeight: FontWeight.w500,
    );

    return ThemeData(
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
      fontFamily: 'Fredoka',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppColors.screenBackground,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.screenBackground,
        foregroundColor: AppColors.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'Fredoka',
          fontSize: 17,
          fontWeight: FontWeight.w500,
          color: AppColors.ink,
        ),
        shape: Border(bottom: BorderSide(color: AppColors.dividerLight)),
        // Flush leading: Flutter's auto back button is a bare IconButton, so
        // it inherits iconButtonTheme below. Tighten its box and the gap to
        // the title so the arrow sits close, the way every pushed screen in
        // the reference prototype does -- not a bordered circle with a wide
        // toolbar gutter around it.
        leadingWidth: 44,
        titleSpacing: 8,
      ),
      // Leave Flutter in charge of queueing, screen-reader announcements,
      // keyboard/navigation insets and actions. The surface alone is ours.
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.dark
            ? const Color(0xEC454B53)
            : const Color(0xECD6D9DD),
        contentTextStyle: AppTypography.bodySm,
        actionTextColor: AppColors.dark
            ? Colors.white
            : const Color(0xFF133D73),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.card)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? AppColors.surface
              : AppColors.inputFill,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 13,
        ),
        hintStyle: TextStyle(color: AppColors.textMuted, fontSize: 15),
        labelStyle: AppTypography.label,
        prefixIconColor: AppColors.textMuted,
        suffixIconColor: AppColors.textMuted,
        prefixIconConstraints: const BoxConstraints(
          minWidth: 46,
          minHeight: 46,
        ),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 46,
          minHeight: 46,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.input)),
          borderSide: BorderSide(color: AppColors.controlOutline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.input)),
          borderSide: BorderSide(color: AppColors.controlOutline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.input)),
          borderSide: BorderSide(color: AppColors.primary),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.input)),
          borderSide: BorderSide(color: AppColors.border),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(double.infinity, AppSizes.buttonHeight),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(14)),
          shape: WidgetStatePropertyAll(buttonShape),
          textStyle: const WidgetStatePropertyAll(buttonText),
          animationDuration: AppMotion.button,
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return AppColors.disabledFill;
            }
            if (states.contains(WidgetState.pressed)) {
              return AppColors.primaryPressed;
            }
            return AppColors.primary;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.disabled)
                ? AppColors.textDisabled
                : AppColors.onPrimary;
          }),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(double.infinity, AppSizes.buttonHeight),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(14)),
          shape: WidgetStatePropertyAll(buttonShape),
          textStyle: const WidgetStatePropertyAll(buttonText),
          animationDuration: AppMotion.button,
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.pressed)
                ? AppColors.pressedFill
                : AppColors.surface;
          }),
          foregroundColor: WidgetStatePropertyAll(AppColors.textRow),
          side: WidgetStatePropertyAll(
            BorderSide(color: AppColors.borderStrong),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? AppColors.textMuted
                : AppColors.primary,
          ),
          // Family must be restated: a theme textStyle replaces the inherited
          // one, and without it every TextButton fell back to the platform font.
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontFamily: 'Fredoka', fontWeight: FontWeight.w600),
          ),
          animationDuration: AppMotion.button,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.surface,
        selectedColor: AppColors.primaryFill,
        disabledColor: AppColors.neutralFill,
        side: BorderSide(color: AppColors.borderStrong),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.chip)),
        ),
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        labelPadding: EdgeInsets.zero,
        labelStyle: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        secondaryLabelStyle: TextStyle(
          fontSize: 13,
          color: AppColors.primaryText,
          fontWeight: FontWeight.w600,
        ),
        checkmarkColor: AppColors.primaryText,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: AppColors.raisedSurface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: AppColors.dark
            ? AppColors.controlOutline
            : AppColors.disabledFill,
        dragHandleSize: Size(36, 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.sheet),
          ),
        ),
      ),
      // Flat by default -- no fill, border, or forced circle. This is what
      // Flutter's auto-generated AppBar back button renders with (it is a
      // bare IconButton with no explicit style), so a bordered-circle
      // default here was showing up as a boxed back button on every pushed
      // screen. Buttons that do want a filled circle (map controls, the
      // profile edit pencil) already build their own via ArangIconButton
      // and are unaffected.
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(AppColors.ink),
        ),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        textColor: AppColors.textRow,
        iconColor: AppColors.textMuted,
        titleTextStyle: TextStyle(
          fontFamily: 'Fredoka',
          fontSize: 15,
          color: AppColors.textRow,
        ),
        subtitleTextStyle: AppTypography.caption,
      ),
      dividerTheme: DividerThemeData(
        color: AppColors.dividerLight,
        thickness: 1,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.raisedSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: AppTypography.displaySm,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadii.card)),
          side: BorderSide(color: AppColors.border),
        ),
      ),
    );
  }

  // Supply Material's actual dark roles, especially the container ladder
  // used by switches, menus and pickers. Changing only brightness leaves
  // those controls with the light scheme's fallbacks.
  static ColorScheme _nightScheme() => ColorScheme.dark(
    primary: AppColors.primary,
    onPrimary: AppColors.onPrimary,
    primaryContainer: AppColors.primaryFill,
    onPrimaryContainer: AppColors.primaryText,
    secondary: AppColors.sky,
    onSecondary: AppColors.onPrimary,
    secondaryContainer: AppColors.primaryFill,
    onSecondaryContainer: AppColors.primaryText,
    tertiary: AppColors.green,
    onTertiary: AppColors.onPrimary,
    tertiaryContainer: AppColors.greenFill,
    onTertiaryContainer: AppColors.greenDark,
    error: AppColors.danger,
    onError: AppColors.onDanger,
    errorContainer: AppColors.dangerFill,
    onErrorContainer: AppColors.dangerDark,
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    onSurfaceVariant: AppColors.textSecondary,
    surfaceDim: AppColors.screenBackground,
    surfaceBright: AppColors.disabledFill,
    surfaceContainerLowest: AppColors.screenBackground,
    surfaceContainerLow: AppColors.surface,
    surfaceContainer: AppColors.inputFill,
    surfaceContainerHigh: AppColors.raisedSurface,
    surfaceContainerHighest: AppColors.neutralFill,
    outline: AppColors.controlOutline,
    outlineVariant: AppColors.border,
    inverseSurface: AppColors.label,
    onInverseSurface: AppColors.screenBackground,
    inversePrimary: AppColors.primaryDeep,
    surfaceTint: Colors.transparent,
  );
}
