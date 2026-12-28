import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../utils/color_utils.dart';
import 'app_colors.dart';
import 'messenger_palette.dart';
import 'surface_colors.dart';
import 'theme_preset.dart';
import 'ui_scale.dart';

const String kInterFontFamily = 'Inter';
const String kNeueMontrealFontFamily = 'NeueMontreal';

TextTheme _applySafe(
  TextTheme theme, {
  required Color bodyColor,
  required Color heroColor,
  required double fontSizeFactor,
  required double letterSpacingDelta,
  required FontWeight fontWeight,
  required bool usesNeueMontreal,
  required bool materialRoles,
}) {
  TextStyle? scale(TextStyle? s, {double? tracking, bool hero = false}) {
    if (s == null) return null;
    final size = s.fontSize == null ? null : s.fontSize! * fontSizeFactor;
    final spacing = !materialRoles && tracking != null && size != null
        ? size * tracking
        : (s.letterSpacing ?? 0);
    final weight = materialRoles && fontWeight == FontWeight.w400
        ? s.fontWeight ?? fontWeight
        : fontWeight;
    return s.copyWith(
      color: hero ? heroColor : bodyColor,
      fontSize: size,
      letterSpacing: spacing + letterSpacingDelta,
      fontWeight: weight,
      fontVariations: usesNeueMontreal || materialRoles
          ? const []
          : [FontVariation('wght', weight.value.toDouble())],
    );
  }

  return TextTheme(
    displayLarge: scale(theme.displayLarge, tracking: -0.035, hero: true),
    displayMedium: scale(theme.displayMedium, tracking: -0.035, hero: true),
    displaySmall: scale(theme.displaySmall, tracking: -0.035, hero: true),
    headlineLarge: scale(theme.headlineLarge, tracking: -0.03),
    headlineMedium: scale(theme.headlineMedium, tracking: -0.03),
    headlineSmall: scale(theme.headlineSmall, tracking: -0.03),
    titleLarge: scale(theme.titleLarge, tracking: -0.025),
    titleMedium: scale(theme.titleMedium, tracking: -0.025),
    titleSmall: scale(theme.titleSmall, tracking: -0.025),
    bodyLarge: scale(theme.bodyLarge),
    bodyMedium: scale(theme.bodyMedium),
    bodySmall: scale(theme.bodySmall),
    labelLarge: scale(theme.labelLarge),
    labelMedium: scale(theme.labelMedium),
    labelSmall: materialRoles
        ? scale(theme.labelSmall)
        : scale(theme.labelSmall)?.copyWith(
            fontSize: 10 * fontSizeFactor,
            letterSpacing: 1.2 + letterSpacingDelta,
            fontWeight: FontWeight.w700,
            fontVariations: usesNeueMontreal
                ? const []
                : const [FontVariation('wght', 700)],
          ),
  );
}

// Vue base colors (src/assets/css/base.css, variables.css)
const _vueAppBg = Color(0xFF19191A); // --app-bg / --vk-header-bg
const _vueUiBg = Color(0xFF1E1E1E); // --ui-bg-default-rgb: 30,30,30

ColorScheme _buildColorScheme(ThemePreset preset, {required bool isDark}) {
  final accent = preset.accent;
  final uiColor =
      preset.uiColorParsed ??
      (isDark ? _vueUiBg : _deriveUiColor(accent, isDark));
  final bgColor = preset.bgColorParsed ?? (isDark ? _vueAppBg : uiColor);
  final onBg = contrastFor(uiColor);
  final onBgVariant = contrastFor(uiColor, secondary: true);
  final surfaceHigh = uiColor;
  final outlineColor = _borderFor(uiColor, isDark);
  final outlineVariant = isDark
      ? Colors.white.withValues(alpha: 0.1)
      : Colors.black.withValues(alpha: 0.1);
  final btnFg = accent.computeLuminance() > 0.35
      ? const Color(0xFF1A1A1B)
      : const Color(0xFFE1E3E6);

  const defaultSecondary = Color(0xFF828282);
  return ColorScheme(
    brightness: isDark ? Brightness.dark : Brightness.light,
    primary: accent,
    onPrimary: btnFg,
    secondary: defaultSecondary,
    onSecondary: Colors.white,
    tertiary: accent,
    onTertiary: btnFg,
    error: const Color(0xFFCF6679),
    onError: Colors.white,
    surface: bgColor,
    onSurface: onBg,
    // Neutralize M3 surface tint so all surface roles stay free of accent blue.
    surfaceTint: bgColor,
    // Explicitly pin every surface container role to uiColor — otherwise
    // ColorScheme derives them via surface + surfaceTint blending and
    // sheets/dialogs end up accent-tinted (e.g. blue-tinted #14141C over #19191A).
    surfaceDim: bgColor,
    surfaceBright: surfaceHigh,
    surfaceContainerLowest: bgColor,
    surfaceContainerLow: surfaceHigh,
    surfaceContainer: surfaceHigh,
    surfaceContainerHigh: surfaceHigh,
    surfaceContainerHighest: surfaceHigh,
    onSurfaceVariant: onBgVariant,
    outline: outlineColor,
    outlineVariant: outlineVariant,
  );
}

/// Resolve the Material 3 [ColorScheme] for the built-in "Material You" theme.
/// On Android [dynamicScheme] is the system palette; everywhere else (or when
/// unavailable) it falls back to the app's own Yamabuki.
ColorScheme _materialYouScheme(
  ColorScheme? dynamicScheme, {
  required bool isDark,
}) {
  if (dynamicScheme != null) {
    return dynamicScheme;
  }
  return ColorScheme.fromSeed(
    seedColor: gokkoYamabuki,
    brightness: isDark ? Brightness.dark : Brightness.light,
  ).copyWith(primary: gokkoYamabuki);
}

/// Accent the "Material You" theme actually renders with, resolved the same
/// way as in `app.dart`: the system dynamic palette on Android, otherwise the
/// seeded fallback. Used to preview the theme (e.g. the preset list swatch)
/// without relying on the placeholder `accentColor` stored on the preset.
Color materialYouAccent({
  ColorScheme? lightDynamic,
  ColorScheme? darkDynamic,
  required bool isDark,
}) {
  final useDynamic = defaultTargetPlatform == TargetPlatform.android;
  final dynamicScheme = useDynamic
      ? (isDark ? darkDynamic : lightDynamic)
      : null;
  return _materialYouScheme(dynamicScheme, isDark: isDark).primary;
}

Color _deriveUiColor(Color accent, bool isDark) {
  if (isDark) {
    final hsl = HSLColor.fromColor(accent);
    return HSLColor.fromAHSL(
      1.0,
      hsl.hue,
      (hsl.saturation * 0.6).clamp(0.0, 1.0),
      (hsl.lightness * 0.15).clamp(0.02, 0.12),
    ).toColor();
  }
  final hsl = HSLColor.fromColor(accent);
  return HSLColor.fromAHSL(
    1.0,
    hsl.hue,
    (hsl.saturation * 0.3).clamp(0.0, 1.0),
    (0.92 + hsl.lightness * 0.06).clamp(0.9, 0.97),
  ).toColor();
}

Color _ensureButtonContrast(
  Color accent,
  Color surface, {
  required bool isDark,
}) {
  if (contrastRatio(accent, surface) >= 4.5) return accent;
  final hsl = HSLColor.fromColor(accent);
  double lightness = hsl.lightness;
  for (int i = 0; i < 20; i++) {
    lightness = isDark ? lightness + 0.04 : lightness - 0.04;
    final candidate = HSLColor.fromAHSL(
      1.0,
      hsl.hue,
      hsl.saturation,
      lightness.clamp(0.0, 1.0),
    ).toColor();
    if (contrastRatio(candidate, surface) >= 4.5) return candidate;
  }
  return isDark
      ? HSLColor.fromAHSL(1.0, hsl.hue, hsl.saturation, 0.6).toColor()
      : HSLColor.fromAHSL(1.0, hsl.hue, hsl.saturation, 0.4).toColor();
}

Color _borderFor(Color bg, bool isDark) {
  final lum = bg.computeLuminance();
  if (isDark) {
    return lum > 0.35 ? const Color(0xFF5C5D5E) : const Color(0xFF2C2D2E);
  }
  return lum > 0.35 ? const Color(0xFFB8B9BA) : const Color(0xFFD8D9DA);
}

/// Widest a modal bottom sheet is allowed to get.
///
/// Phones are narrower than this, so the cap only takes effect on tablets and
/// desktop, where a full-width sheet reads as a mobile app pretending to be a
/// desktop one. Matches the desktop right sidebar's usable width band.
const BoxConstraints kSheetMaxWidthConstraints = BoxConstraints(maxWidth: 640);

/// Hand pointer while a control is enabled, plain arrow while disabled.
///
/// Material's own default is `WidgetStateMouseCursor.adaptiveClickable`, which
/// resolves to the hand pointer only on web — on every desktop target Glaze
/// builds for it degrades to the plain arrow, so a button reads as inert on
/// hover. Overriding it here is the one place that reaches every Material
/// control at once.
final WidgetStateProperty<MouseCursor?> _clickableCursor =
    WidgetStateProperty.resolveWith<MouseCursor?>((states) {
      return states.contains(WidgetState.disabled)
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click;
    });

WidgetStateProperty<Color?> _enabledOnly(Color color) =>
    WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled) ? null : color,
    );

ButtonStyle _clickableStyle(ButtonStyle? style) =>
    (style ?? const ButtonStyle()).copyWith(mouseCursor: _clickableCursor);

/// Force the hand pointer onto the Material controls whose themes expose a
/// cursor, so desktop hover matches the web behaviour Flutter gives for free.
ThemeData _withPointerCursors(ThemeData theme) {
  return theme.copyWith(
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: _clickableStyle(theme.elevatedButtonTheme.style),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: _clickableStyle(theme.filledButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: _clickableStyle(theme.outlinedButtonTheme.style),
    ),
    textButtonTheme: TextButtonThemeData(
      style: _clickableStyle(theme.textButtonTheme.style),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: _clickableStyle(theme.iconButtonTheme.style),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: _clickableStyle(theme.segmentedButtonTheme.style),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: _clickableStyle(theme.menuButtonTheme.style),
    ),
    listTileTheme: theme.listTileTheme.copyWith(mouseCursor: _clickableCursor),
    checkboxTheme: theme.checkboxTheme.copyWith(mouseCursor: _clickableCursor),
    radioTheme: theme.radioTheme.copyWith(mouseCursor: _clickableCursor),
    switchTheme: theme.switchTheme.copyWith(mouseCursor: _clickableCursor),
    floatingActionButtonTheme: theme.floatingActionButtonTheme.copyWith(
      mouseCursor: _clickableCursor,
    ),
    tabBarTheme: theme.tabBarTheme.copyWith(mouseCursor: _clickableCursor),
  );
}

class AppTheme {
  /// Pure [ColorScheme] derived directly from [preset] without waiting on
  /// [MaterialApp]'s animated theme transition.
  ///
  /// [accent] stands in for a built-in theme's own. Imported themes ignore it.
  static ColorScheme colorSchemeFor(
    ThemePreset preset, {
    required bool isDark,
    ColorScheme? dynamicScheme,
    Color? accent,
  }) {
    if (!preset.usesSolidSurfaces) {
      return _buildColorScheme(preset, isDark: isDark);
    }
    final systemScheme = preset.isMaterialYou
        ? _materialYouScheme(dynamicScheme, isDark: isDark)
        : null;
    return messengerColorScheme(
      brightness: isDark ? Brightness.dark : Brightness.light,
      accent: accent ?? systemScheme?.primary ?? preset.accent,
      systemScheme: systemScheme,
      pureBlack: preset.palettePureBlack,
    );
  }

  static ThemeData dark(
    ThemePreset preset, {
    String? fontFamily = kNeueMontrealFontFamily,
    List<String>? fontFamilyFallback,
    ColorScheme? dynamicScheme,
    Color? accent,
  }) {
    return _build(
      preset,
      true,
      fontFamily,
      fontFamilyFallback,
      dynamicScheme,
      accent,
    );
  }

  static ThemeData light(
    ThemePreset preset, {
    String? fontFamily = kNeueMontrealFontFamily,
    List<String>? fontFamilyFallback,
    ColorScheme? dynamicScheme,
    Color? accent,
  }) {
    return _build(
      preset,
      false,
      fontFamily,
      fontFamilyFallback,
      dynamicScheme,
      accent,
    );
  }

  static ThemeData _build(
    ThemePreset preset,
    bool isDark,
    String? requestedFontFamily,
    List<String>? systemFallback,
    ColorScheme? dynamicScheme,
    Color? accent,
  ) {
    final solid = preset.usesSolidSurfaces;
    final glaze = preset.usesGlazePalette;
    final fontFamily =
        requestedFontFamily == kNeueMontrealFontFamily &&
            preset.uiFontMode != 'glaze'
        ? null
        : requestedFontFamily;
    final usesNeueMontreal = fontFamily == kNeueMontrealFontFamily;
    final fallback = usesNeueMontreal
        ? [kInterFontFamily, ...?systemFallback]
        : systemFallback;
    final corner = preset.cornerScale.clamp(0.0, 4.0);
    final avatar = preset.avatarRoundness.clamp(0.0, 1.0);
    final colorScheme = colorSchemeFor(
      preset,
      isDark: isDark,
      dynamicScheme: dynamicScheme,
      accent: accent,
    );
    final surfaces = GlazeSurfaceColors.fromScheme(
      colorScheme,
      glaze: glaze,
      glassOpacity: preset.surfaceOpacity < 1 ? preset.surfaceOpacity : null,
    );
    final uiSize = preset.uiFontSizeValue;
    final uiSpacing = preset.uiLetterSpacing;
    final uiWeight = preset.uiFontWeightValue;
    final scaleFactor = preset.uiFontSize is num ? uiSize / 15.0 : 1.0;
    final glazeColors = GlazeColors.fromPreset(
      preset,
      isDark: isDark,
      solidScheme: solid ? colorScheme : null,
    );
    final btnBg = solid
        ? colorScheme.primaryFixed
        : _ensureButtonContrast(
            colorScheme.primary,
            colorScheme.surface,
            isDark: isDark,
          );
    final btnFg = solid
        ? colorScheme.onPrimaryFixed
        : highContrastForeground(btnBg);

    final buildBase = isDark ? FlexThemeData.dark : FlexThemeData.light;
    final base = buildBase(
      colorScheme: colorScheme,
      useMaterial3: true,
      blendLevel: 0,
      subThemesData: FlexSubThemesData(
        inputDecoratorIsFilled: true,
        inputDecoratorBorderType: FlexInputBorderType.outline,
        cardRadius: kGlazeCardRadius * corner,
        dialogRadius: kGlazeCardRadius * corner,
      ),
      visualDensity: VisualDensity.compact,
      fontFamily: fontFamily,
      fontFamilyFallback: fallback,
    );

    final theme = base.copyWith(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: surfaces.canvas,
      canvasColor: surfaces.canvas,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colorScheme.primary,
        selectionHandleColor: colorScheme.primary,
        selectionColor: colorScheme.primary.withValues(alpha: 0.3),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaces.elevatedSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kGlazeSheetRadius * corner),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfaces.elevatedSurface,
        modalBackgroundColor: surfaces.elevatedSurface,
        surfaceTintColor: glaze ? Colors.transparent : colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(kGlazeSheetRadius * corner),
          ),
        ),
        // `showModalBottomSheet` falls back to this when a call site passes no
        // constraints of its own, so one line here caps every sheet in the app.
        // Without it a sheet spans the whole window on desktop — a full-width
        // band across a 1080p monitor to pick "Rename" — while on phones the
        // cap never binds.
        constraints: kSheetMaxWidthConstraints,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: glaze
            ? surfaces.elevatedSurface
            : colorScheme.surfaceContainerHighest,
        surfaceTintColor: glaze ? Colors.transparent : colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kGlazeControlRadius * corner),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        color: solid
            ? colorScheme.surfaceContainer
            : (isDark
                  ? colorScheme.surfaceContainerHighest
                  : colorScheme.surface),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kGlazeCardRadius * corner),
          side: BorderSide(
            color: solid ? colorScheme.outlineVariant : colorScheme.outline,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerHighest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kGlazeControlRadius * corner),
          borderSide: BorderSide(color: surfaces.hairlineBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kGlazeControlRadius * corner),
          borderSide: BorderSide(color: surfaces.hairlineBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kGlazeControlRadius * corner),
          borderSide: BorderSide(color: colorScheme.primary),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: btnBg,
          foregroundColor: btnFg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8 * corner),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: (base.filledButtonTheme.style ?? const ButtonStyle()).copyWith(
          // Built-ins fill with the large-fill accent; null when disabled
          // falls through to the default disabled colours.
          backgroundColor: solid
              ? _enabledOnly(colorScheme.primaryFixed)
              : null,
          foregroundColor: solid
              ? _enabledOnly(colorScheme.onPrimaryFixed)
              : null,
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kGlazeSheetRadius * corner),
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: (base.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kGlazeSheetRadius * corner),
            ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: (base.textButtonTheme.style ?? const ButtonStyle()).copyWith(
          foregroundColor: WidgetStatePropertyAll(colorScheme.onSurface),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kGlazeSheetRadius * corner),
            ),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: (base.iconButtonTheme.style ?? const ButtonStyle()).copyWith(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kGlazeSheetRadius * corner),
            ),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (solid && states.contains(WidgetState.selected)) {
            return colorScheme.onPrimary;
          }
          return Colors.white;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return colorScheme.primary;
          return colorScheme.onSurface.withValues(alpha: 0.3);
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      iconTheme: IconThemeData(color: colorScheme.onSurface),
      textTheme: _applySafe(
        base.typography.englishLike
            .merge(base.textTheme)
            .apply(fontFamily: fontFamily, fontFamilyFallback: fallback),
        bodyColor: colorScheme.onSurface,
        heroColor: !glaze && solid && isDark
            ? Colors.white
            : colorScheme.onSurface,
        fontSizeFactor: scaleFactor,
        letterSpacingDelta: uiSpacing,
        fontWeight: uiWeight,
        usesNeueMontreal: usesNeueMontreal,
        materialRoles: glaze,
      ),
      extensions: [
        GlazeUiScale(cornerScale: corner, avatarRoundness: avatar),
        surfaces,
        glazeColors,
        GptMarkdownThemeData(
          brightness: colorScheme.brightness,
          highlightColor: colorScheme.primary.withAlpha(40),
          linkColor: colorScheme.primary,
          linkHoverColor: colorScheme.primary.withAlpha(180),
          hrLineColor: colorScheme.outline,
          h1: TextStyle(
            color: colorScheme.onSurface,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
          h2: TextStyle(
            color: colorScheme.onSurface,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
          h3: TextStyle(
            color: colorScheme.onSurface,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
          h4: TextStyle(
            color: colorScheme.onSurface,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
          h5: TextStyle(
            color: colorScheme.onSurfaceVariant,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          h6: TextStyle(
            color: colorScheme.onSurfaceVariant,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );

    return _withPointerCursors(theme);
  }
}
