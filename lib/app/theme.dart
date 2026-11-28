import 'package:chinese_font_library/chinese_font_library.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:material_ui/material_ui.dart' as m;

/// Appearance model matching the reference app (AppThemePreset / DarkThemeStyle /
/// LightThemeBackgroundStyle / DarkThemeGlowPosition / AppCardSizeLevel 1..12, default 5).
enum ThemePreset { dark, light }

/// Dark styles. Colours re-derived from the reference palette table (bg, gradient
/// stops, surfaces, accent) so a user switching apps sees the same mood.
enum DarkStyle {
  pureBlack('pure_black', '纯黑', Color(0xFF050505), [Color(0xFF050505), Color(0xFF050505), Color(0xFF050505)], Color(0xFF121212), Color(0xFF1E1E1E), Color(0xFF2C2C2C), Color(0xFF7FA6FF)),
  obsidianViolet('obsidian_violet', '曜石暗紫', Color(0xFF0B0A10), [Color(0xFF181126), Color(0xFF110F18), Color(0xFF08080C)], Color(0xFF171522), Color(0xFF272033), Color(0xFF382E47), Color(0xFF9E88E8)),
  midnightBlue('midnight_blue', '子夜深蓝', Color(0xFF080C12), [Color(0xFF10203A), Color(0xFF0F1726), Color(0xFF070A0F)], Color(0xFF121A24), Color(0xFF223046), Color(0xFF314762), Color(0xFF72A7FF)),
  pineGreen('pine_green', '松影暗绿', Color(0xFF09110D), [Color(0xFF112219), Color(0xFF0F1712), Color(0xFF060906)], Color(0xFF121A15), Color(0xFF243227), Color(0xFF344838), Color(0xFF73B98E)),
  graphite('graphite', '石墨深灰', Color(0xFF0B0D10), [Color(0xFF14181E), Color(0xFF111419), Color(0xFF090A0C)], Color(0xFF151A20), Color(0xFF262D36), Color(0xFF37414E), Color(0xFF9BA8B8)),
  emberOrange('ember_orange', '余烬暗橙', Color(0xFF110C09), [Color(0xFF25170F), Color(0xFF17120E), Color(0xFF080706)], Color(0xFF1A1512), Color(0xFF33261D), Color(0xFF4A3728), Color(0xFFD29454)),
  noirMagenta('noir_magenta', '夜幕品红', Color(0xFF110811), [Color(0xFF240F24), Color(0xFF170E17), Color(0xFF090709)], Color(0xFF1A121A), Color(0xFF311F31), Color(0xFF472C47), Color(0xFFC078AF));

  const DarkStyle(this.key, this.label, this.bg, this.gradient, this.surface, this.surfaceRaised, this.stroke, this.accent);
  final String key, label;
  final Color bg, surface, surfaceRaised, stroke, accent;
  final List<Color> gradient;
  static DarkStyle byKey(String? k) => values.firstWhere((e) => e.key == k, orElse: () => emberOrange);
}

enum LightStyle {
  plainWhite('plain_white', '素白', [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF)], Color(0xFF006C90)),
  morningBlue('morning_blue', '晨雾蔚蓝', [Color(0xFFF1F7FD), Color(0xFFD6ECFB), Color(0xFFCDE8FA), Color(0xFFDCF4EB)], Color(0xFF2A6FB6)),
  sakuraBlush('sakura_blush', '樱语柔粉', [Color(0xFFFFF5F9), Color(0xFFF9DCE8), Color(0xFFF2E2F1), Color(0xFFE9F1DD)], Color(0xFFB45A79)),
  irisBreeze('iris_breeze', '鸢尾晴岚', [Color(0xFFF6F4FE), Color(0xFFE2D8FB), Color(0xFFDCE5FA), Color(0xFFDEF1EA)], Color(0xFF6F65C9)),
  springMint('spring_mint', '春芽薄荷', [Color(0xFFF4FCF6), Color(0xFFD1EBCB), Color(0xFFDFF0DA), Color(0xFFF0F6DA)], Color(0xFF2F7E67)),
  apricotDawn('apricot_dawn', '杏霞晨光', [Color(0xFFFFF8F2), Color(0xFFFEDFC5), Color(0xFFFEE7D3), Color(0xFFFFF1E4)], Color(0xFFB66D2F)),
  coralHaze('coral_haze', '珊瑚轻霞', [Color(0xFFFFF4EF), Color(0xFFFDD5CA), Color(0xFFFDE0D0), Color(0xFFEFE7FB)], Color(0xFFBF655C));

  const LightStyle(this.key, this.label, this.gradient, this.accent);
  final String key, label;
  final List<Color> gradient;
  final Color accent;
  static LightStyle byKey(String? k) => values.firstWhere((e) => e.key == k, orElse: () => plainWhite);
}

enum GlowPosition {
  leftTop('left_top', '左上', Alignment.topLeft),
  centerTop('center_top', '中上', Alignment.topCenter),
  rightTop('right_top', '右上', Alignment.topRight);

  const GlowPosition(this.key, this.label, this.alignment);
  final String key, label;
  final Alignment alignment;
  static GlowPosition byKey(String? k) => values.firstWhere((e) => e.key == k, orElse: () => leftTop);
}

/// Resolved palette used by every widget. Built from the appearance settings.
///
/// The upstream mood colours (background, gradient, surfaces, stroke, accent) are kept as
/// the reference app defines them; everything derived from them (on-colours, text levels,
/// error, the accent's tonal swatch and the Material sub-themes used by settings_ui and
/// the text-field bridge) comes from one FlexColorScheme seeded by the accent, so every
/// style gets matching contrast instead of hand-picked greys.
class Palette {
  const Palette({
    required this.dark,
    required this.bg,
    required this.gradient,
    required this.glow,
    required this.surface,
    required this.surfaceRaised,
    required this.stroke,
    required this.accent,
    required this.onAccent,
    required this.text,
    required this.textSecondary,
    required this.focus,
    required this.flex,
  });

  final bool dark;
  final Color bg, surface, surfaceRaised, stroke, accent, onAccent, text, textSecondary, focus;
  final List<Color> gradient;
  final Alignment glow;

  /// The FlexColorScheme this palette was derived from.
  final FlexColorScheme flex;
  m.ColorScheme get scheme => _schemes[flex] ??= flex.toScheme;
  static final _schemes = Expando<m.ColorScheme>();
  static final _cache = <String, Palette>{};

  static const danger = Color(0xFFFF6B6B);
  static const success = Color(0xFF5BC27A);
  static const warning = Color(0xFFF2C94C);

  static double contrast(Color a, Color b) {
    final l1 = a.computeLuminance(), l2 = b.computeLuminance();
    return ((l1 > l2 ? l1 : l2) + .05) / ((l1 > l2 ? l2 : l1) + .05);
  }

  /// FlexColorScheme's on-colour for the kept accent when it is readable (4.5:1),
  /// otherwise its darkest or lightest tone, whichever reads better.
  static Color _onAccent(m.ColorScheme sc, Color accent) {
    if (contrast(sc.onPrimary, accent) >= 4.5) return sc.onPrimary;
    final dark = sc.brightness == Brightness.dark ? sc.surfaceContainerLowest : sc.onSurface;
    final light = sc.brightness == Brightness.dark ? sc.onSurface : sc.surfaceContainerLowest;
    final best = [dark, const Color(0xFF101010), light, const Color(0xFFFFFFFF)];
    best.sort((a, b) => contrast(b, accent).compareTo(contrast(a, accent)));
    return best.first;
  }

  static FlexColorScheme _flex({required bool dark, required Color accent, required Color bg, required Color surface}) {
    const sub = FlexSubThemesData(
      defaultRadius: Tv.radius,
      inputDecoratorIsFilled: true,
      inputDecoratorBorderType: FlexInputBorderType.outline,
      inputDecoratorRadius: Tv.radius - 2,
      inputDecoratorFocusedBorderWidth: 2,
      inputDecoratorUnfocusedHasBorder: true,
      switchSchemeColor: SchemeColor.primary,
      sliderBaseSchemeColor: SchemeColor.primary,
      interactionEffects: true,
      blendOnLevel: 10,
    );
    // keepPrimary: the accent stays exactly the upstream colour; FlexTones.vivid gives
    // the rest of the tonal palette enough chroma to read on a TV panel.
    const keys = FlexKeyColors(useKeyColors: true, keepPrimary: true);
    return dark
        ? FlexColorScheme.dark(
            primary: accent,
            primaryLightRef: accent,
            scaffoldBackground: bg,
            surface: surface,
            keyColors: keys,
            tones: FlexTones.vivid(Brightness.dark),
            surfaceMode: FlexSurfaceMode.highScaffoldLowSurface,
            blendLevel: 12,
            subThemesData: sub,
            useMaterial3: true,
          )
        : FlexColorScheme.light(
            primary: accent,

            scaffoldBackground: bg,
            keyColors: keys,
            tones: FlexTones.vivid(Brightness.light),
            surfaceMode: FlexSurfaceMode.highScaffoldLowSurface,
            blendLevel: 6,
            subThemesData: sub,
            useMaterial3: true,
          );
  }

  factory Palette.resolve({required ThemePreset preset, required DarkStyle darkStyle, required LightStyle lightStyle, required GlowPosition glow, bool accentFollowsTheme = true}) =>
      _cache['${preset.name}|${darkStyle.key}|${lightStyle.key}|${glow.key}|$accentFollowsTheme'] ??= Palette._resolve(
        preset: preset,
        darkStyle: darkStyle,
        lightStyle: lightStyle,
        glow: glow,
        accentFollowsTheme: accentFollowsTheme,
      );

  static Palette _resolve({required ThemePreset preset, required DarkStyle darkStyle, required LightStyle lightStyle, required GlowPosition glow, required bool accentFollowsTheme}) {
    const neutralAccent = Color(0xFF00A4DC); // Emby blue, used when accent does not follow theme.
    if (preset == ThemePreset.dark) {
      final accent = accentFollowsTheme ? darkStyle.accent : neutralAccent;
      final f = _flex(dark: true, accent: accent, bg: darkStyle.bg, surface: darkStyle.surface);
      final sc = f.toScheme;
      return Palette(
        dark: true,
        bg: darkStyle.bg,
        gradient: darkStyle.gradient,
        glow: glow.alignment,
        surface: darkStyle.surface,
        surfaceRaised: darkStyle.surfaceRaised,
        stroke: darkStyle.stroke,
        accent: accent,
        onAccent: _onAccent(sc, accent),
        text: sc.onSurface,
        textSecondary: sc.onSurfaceVariant,
        focus: const Color(0xFFFFFFFF),
        flex: f,
      );
    }
    final accent = accentFollowsTheme ? lightStyle.accent : const Color(0xFF006C90);
    final bg = lightStyle.gradient.first;
    final f = _flex(dark: false, accent: accent, bg: bg, surface: const Color(0xFFFFFFFF));
    final sc = f.toScheme;
    return Palette(
      dark: false,
      bg: bg,
      gradient: lightStyle.gradient.sublist(1),
      glow: glow.alignment,
      surface: const Color(0xFFFFFFFF),
      surfaceRaised: sc.surfaceContainerHigh,
      stroke: sc.outlineVariant,
      accent: accent,
      onAccent: _onAccent(sc, accent),
      text: sc.onSurface,
      textSecondary: sc.onSurfaceVariant,
      focus: sc.onSurface,
      flex: f,
    );
  }
}

/// Material theme for the parts that read `Theme.of` (fluent_ui's own Material ancestor,
/// settings_ui), generated by FlexColorScheme from the same palette.
m.ThemeData buildMaterialTheme(Palette p) => p.flex.toTheme.copyWith(scaffoldBackgroundColor: p.bg);

/// 10-foot layout tokens for a 960×540 dp canvas (1920×1080 @2x).
abstract final class Tv {
  static const safeH = 48.0;
  static const safeV = 27.0;
  static EdgeInsets overscan(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return EdgeInsets.symmetric(horizontal: (size.width * .05).clamp(safeH, double.infinity), vertical: (size.height * .05).clamp(safeV, double.infinity));
  }

  static const gap = 16.0;
  static const gapSmall = 8.0;
  static const gapLarge = 24.0;
  static const radius = 10.0;

  /// Poster width for card size level 1..12 (default 5 = 128 dp, ~6 posters per row).
  static double posterWidth(int level) => 88.0 + level.clamp(1, 12) * 8.0;
}

TextStyle _cjk(double size, FontWeight w, Color c, double h) => TextStyle(fontSize: size, fontWeight: w, color: c, height: h).useSystemChineseFont();

FluentThemeData buildFluentTheme(Palette p) {
  final typography = Typography.raw(
    display: _cjk(36, FontWeight.w700, p.text, 1.2),
    titleLarge: _cjk(28, FontWeight.w700, p.text, 1.25),
    title: _cjk(24, FontWeight.w600, p.text, 1.25),
    subtitle: _cjk(20, FontWeight.w600, p.text, 1.3),
    bodyLarge: _cjk(18, FontWeight.w400, p.text, 1.4),
    bodyStrong: _cjk(16, FontWeight.w600, p.text, 1.4),
    body: _cjk(16, FontWeight.w400, p.text, 1.4),
    caption: _cjk(14, FontWeight.w400, p.textSecondary, 1.35),
  );
  // Fluent's accent swatch, stepped with FlexColorScheme's colour extensions so hover,
  // pressed and selected states of fluent controls stay in the accent's hue.
  final a = p.accent;
  final swatch = AccentColor.swatch({'darkest': a.darken(24), 'darker': a.darken(16), 'dark': a.darken(8), 'normal': a, 'light': a.lighten(8), 'lighter': a.lighten(16), 'lightest': a.lighten(24)});
  const pad = WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18, vertical: 10));
  return FluentThemeData(
    brightness: p.dark ? Brightness.dark : Brightness.light,
    accentColor: swatch,
    scaffoldBackgroundColor: p.bg,
    micaBackgroundColor: p.bg,
    cardColor: p.surface,
    typography: typography,
    iconTheme: IconThemeData(size: 20, color: p.text),
    focusTheme: FocusThemeData(
      borderRadius: BorderRadius.circular(Tv.radius),
      primaryBorder: BorderSide(color: p.focus, width: 3),
      secondaryBorder: BorderSide(color: p.bg, width: 2),
      glowFactor: 0, // glow is painted over the control and kills label contrast
      renderOutside: true,
    ),
    buttonTheme: ButtonThemeData(
      defaultButtonStyle: ButtonStyle(
        padding: pad,
        textStyle: WidgetStatePropertyAll(_cjk(16, FontWeight.w600, p.text, 1.2)),
        backgroundColor: WidgetStateProperty.resolveWith((s) {
          if (s.isDisabled) return p.surface;
          if (s.isFocused || s.isHovered) return p.surfaceRaised;
          return p.surface;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.isDisabled ? p.textSecondary.withValues(alpha: .6) : p.text),
      ),
      filledButtonStyle: ButtonStyle(padding: pad, textStyle: WidgetStatePropertyAll(_cjk(16, FontWeight.w600, p.onAccent, 1.2)), foregroundColor: WidgetStatePropertyAll(p.onAccent)),
    ),
  );
}

/// Inherited palette so widgets don't depend on FluentTheme internals.
class PaletteScope extends InheritedWidget {
  const PaletteScope({required this.palette, required this.cardLevel, required this.focusBorder, this.resolutionStyle = 'short', required super.child, super.key});
  final Palette palette;
  final int cardLevel;
  final bool focusBorder;
  final String resolutionStyle;
  static PaletteScope of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<PaletteScope>()!;
  @override
  bool updateShouldNotify(PaletteScope old) => old.palette != palette || old.cardLevel != cardLevel || old.focusBorder != focusBorder || old.resolutionStyle != resolutionStyle;
}

extension PaletteX on BuildContext {
  Palette get pal => PaletteScope.of(this).palette;
  Typography get type => FluentTheme.of(this).typography;
}

/// Full-screen backdrop: base colour, three-stop gradient and a soft corner glow (dark).
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.bg,
        gradient: p.gradient.toSet().length > 1 ? LinearGradient(begin: p.glow, end: -p.glow, colors: p.gradient, stops: const [0, .68, 1]) : null,
      ),
      child: child,
    );
  }
}
