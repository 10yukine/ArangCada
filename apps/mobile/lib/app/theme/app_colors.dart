import 'package:flutter/material.dart';

/// ArangCada colour palette.
///
/// The identity is anchored on two supplied brand colours:
///
///   Brand Blue  #1262D0  (HSL 215 84% 44%) -- deep, civic, trustworthy
///   Sky         #53B8F6  (HSL 202 90% 65%) -- light support accent
///
/// Contrast budget (WCAG 2.1, measured, not guessed):
///
///   white       on #1262D0 -> 5.70:1   AA  (button labels)
///   #1262D0     on white   -> 5.70:1   AA  (links, text buttons)
///   #1262D0     on #F6F9FD -> 5.36:1   AA  (links on the app background)
///   #0B4699     on #E4F0FE -> 7.74:1   AAA (chip/badge text)
///   #53B8F6     on white   -> 2.20:1   FAIL
///
/// That last line is the load-bearing rule: [sky] is a decoration colour --
/// map route casing, gradients, illustration, focus glow, dark surfaces. It
/// must never carry body text on a light background. Everything that has to
/// be *read* or *tapped* uses [primary].
///
/// The neutrals are cut cool (hue 213-215, saturation 8-22%) so the blue reads
/// as the native accent of the surface rather than a colour dropped onto an
/// unrelated beige. Their lightness values are matched to the warm ramp they
/// replaced, so every contrast relationship the UI already relied on survives
/// the recolour unchanged.
///
/// Dark: the same roles on a charcoal ground with a restrained blue undertone. Fills that carry white text by
/// day carry [onPrimary] and [onDanger], which turn dark by night because the
/// blue and the red get lighter. test/app/dark_theme_test.dart measures both.
abstract final class AppColors {
  /// Set by ArangCadaApp before anything is drawn. Every color below follows,
  /// so nothing that uses one can be const.
  static bool dark = false;
  static Color _pick(int light, int night) => Color(dark ? night : light);

  /// Text and icons on [primary], [danger] and [green].
  static Color get onPrimary => _pick(0xFFFFFFFF, 0xFF102339);
  static Color get onDanger => _pick(0xFFFFFFFF, 0xFF340D12);

  // --- Text -----------------------------------------------------------------
  static Color get ink => _pick(0xFF0F1A28, 0xFFEBEFF3);
  static Color get textSecondary => _pick(0xFF48586B, 0xFFBFC7D0);
  static Color get textMuted => _pick(0xFF5A6A7D, 0xFFA3AFBC);
  static Color get textRow => _pick(0xFF2B3B4D, 0xFFD5DDE5);
  static Color get label => _pick(0xFF1A2736, 0xFFE0E5EB);
  static Color get textDisabled => _pick(0xFF8493A5, 0xFF8895A3);

  // --- Surfaces and lines ---------------------------------------------------
  static Color get screenBackground => _pick(0xFFF8FAFC, 0xFF111519);
  static Color get surface => _pick(0xFFFFFFFF, 0xFF1B2127);

  /// An overlay lifts one step above content without an accent-colored tint.
  static Color get raisedSurface => _pick(0xFFFFFFFF, 0xFF272E36);

  /// Input edges and the sheet grip must read more clearly than card dividers.
  static Color get controlOutline => _pick(0xFFC4D3E5, 0xFF7D8B99);
  static Color get inputFill => _pick(0xFFF4F7FA, 0xFF232A31);
  static Color get pressedFill => _pick(0xFFE8F0FA, 0xFF2B3948);
  static Color get neutralFill => _pick(0xFFE9F0F8, 0xFF2B343D);
  static Color get border => _pick(0xFFDBE5F1, 0xFF303942);
  static Color get borderStrong => _pick(0xFFC4D3E5, 0xFF49545F);
  static Color get dividerLight => _pick(0xFFE9F0F8, 0xFF2A3139);
  static Color get disabledFill => _pick(0xFFCCD8E6, 0xFF323B44);

  // --- Brand ----------------------------------------------------------------
  // Shadow tints. These are `ink` (0F1A28) at three alphas. They previously hardcoded
  // 1F1E1D, the ink of the superseded warm-brown palette, which tinted every
  // card shadow in the app faintly brown on an otherwise blue product.
  static const shadowLight = Color(0x140F1A28); // ~8%  cards, sheets
  static const shadowMedium = Color(0x1F0F1A28); // ~12% brand mark, overlays
  static const shadowStrong = Color(0x240F1A28); // ~14% floating nav

  static Color get primary => _pick(0xFF1262D0, 0xFF85BAFF);
  static Color get primaryPressed => _pick(0xFF0E4EA6, 0xFFAFD0FF);

  /// Deepest brand step. Navy anchor for dark rails, headers, and the
  /// admin console sidebar.
  static Color get primaryDeep => _pick(0xFF0C2340, 0xFF0C2340);

  /// The light brand accent. Decoration only -- see the class doc.
  static Color get sky => _pick(0xFF53B8F6, 0xFF53B8F6);

  /// Softer [sky] step for gradient tails and low-emphasis map fills.
  static Color get skySoft => _pick(0xFF9BD5FA, 0xFF2F6F9E);

  /// Tinted background for brand chips, badges, and selected states.
  static Color get primaryFill => _pick(0xFFE4F0FE, 0xFF243B54);

  /// Text and icons drawn on [primaryFill]. 7.74:1 against it.
  static Color get primaryText => _pick(0xFF0B4699, 0xFFBFDBFF);

  // --- Status ---------------------------------------------------------------
  // Success, warning, and danger keep their universal hues. A blue "danger"
  // would be indefensible in an SOS flow. They are only re-cut so their tints
  // sit on the cool neutral ramp instead of the old warm one.
  static Color get green => _pick(0xFF0E7A5A, 0xFF76D4AF);
  static Color get greenDark => _pick(0xFF0A6349, 0xFFA0E6C9);
  static Color get greenFill => _pick(0xFFDFF3EB, 0xFF203C32);
  static Color get amberFill => _pick(0xFFFCEFD6, 0xFF40341F);
  static Color get amberText => _pick(0xFF7A5210, 0xFFF2CF86);

  static Color get danger => _pick(0xFFC22F26, 0xFFFF9C94);
  static Color get dangerDark => _pick(0xFFA82920, 0xFFFFB8B1);
  static Color get dangerDeep => _pick(0xFF8E211A, 0xFFFFD0CB);
  static Color get dangerFill => _pick(0xFFFCEAE8, 0xFF44272B);
  static Color get dangerBorder => _pick(0xFFEDA9A2, 0xFF865650);
}
