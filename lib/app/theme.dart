import 'package:chinese_font_library/chinese_font_library.dart';
import 'package:fluent_ui/fluent_ui.dart';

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
  });

  final bool dark;
  final Color bg, surface, surfaceRaised, stroke, accent, onAccent, text, textSecondary, focus;
  final List<Color> gradient;
  final Alignment glow;

  static const danger = Color(0xFFFF6B6B);
  static const success = Color(0xFF5BC27A);
  static const warning = Color(0xFFF2C94C);

  factory Palette.resolve({required ThemePreset preset, required DarkStyle darkStyle, required LightStyle lightStyle, required GlowPosition glow, bool accentFollowsTheme = true}) {
    const neutralAccent = Color(0xFF00A4DC); // Emby blue, used when accent does not follow theme.
    if (preset == ThemePreset.dark) {
      final accent = accentFollowsTheme ? darkStyle.accent : neutralAccent;
      return Palette(
        dark: true,
        bg: darkStyle.bg,
        gradient: darkStyle.gradient,
        glow: glow.alignment,
        surface: darkStyle.surface,
        surfaceRaised: darkStyle.surfaceRaised,
        stroke: darkStyle.stroke,
        accent: accent,
        onAccent: accent.computeLuminance() > 0.45 ? const Color(0xFF101010) : const Color(0xFFFFFFFF),
        text: const Color(0xFFF2F4F7),
        textSecondary: const Color(0xFFB1BAC7),
        focus: const Color(0xFFFFFFFF),
      );
    }
    final accent = accentFollowsTheme ? lightStyle.accent : const Color(0xFF006C90);
    return Palette(
      dark: false,
      bg: lightStyle.gradient.first,
      gradient: lightStyle.gradient.sublist(1),
      glow: glow.alignment,
      surface: const Color(0xFFFFFFFF),
      surfaceRaised: const Color(0xFFF1F4F8),
      stroke: const Color(0xFFD3DAE4),
      accent: accent,
      onAccent: const Color(0xFFFFFFFF),
      text: const Color(0xFF111827),
      textSecondary: const Color(0xFF4D5766),
      focus: const Color(0xFF111827),
    );
  }
}

/// 10-foot layout tokens for a 960×540 dp canvas (1920×1080 @2x).
abstract final class Tv {
  static const safeH = 48.0;
  static const safeV = 27.0;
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
  final swatch = AccentColor.swatch({'darkest': p.accent, 'darker': p.accent, 'dark': p.accent, 'normal': p.accent, 'light': p.accent, 'lighter': p.accent, 'lightest': p.accent});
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
  const PaletteScope({required this.palette, required this.cardLevel, required this.focusBorder, required super.child, super.key});
  final Palette palette;
  final int cardLevel;
  final bool focusBorder;
  static PaletteScope of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<PaletteScope>()!;
  @override
  bool updateShouldNotify(PaletteScope old) => old.palette != palette || old.cardLevel != cardLevel || old.focusBorder != focusBorder;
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
