// tv_textfield is built on the SDK's package:flutter/material.dart, whereas fluent_ui
// and settings_ui use the standalone package:material_ui. The two define distinct
// Theme/Material/InputDecoration types, so the bridge for tv_textfield must use the
// SDK copy. Keeping it in one file confines the deprecated import.
// ignore_for_file: deprecated_member_use
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' as m;
import 'package:flutter/widgets.dart';

import '../theme.dart';

BoxDecoration tvFocusDecoration(Palette p) => BoxDecoration(
  borderRadius: BorderRadius.circular(Tv.radius),
  border: Border.all(color: p.focus, width: 3),
);

/// Filled, bordered input so empty fields read as fields from the couch.
m.InputDecoration tvInputDecoration(Palette p, String? hint) => m.InputDecoration(
  hintText: hint,
  filled: true,
  fillColor: p.surfaceRaised,
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  enabledBorder: m.OutlineInputBorder(
    borderRadius: BorderRadius.circular(Tv.radius - 2),
    borderSide: BorderSide(color: p.stroke),
  ),
  focusedBorder: m.OutlineInputBorder(
    borderRadius: BorderRadius.circular(Tv.radius - 2),
    borderSide: BorderSide(color: p.accent, width: 2),
  ),
  border: m.OutlineInputBorder(borderRadius: BorderRadius.circular(Tv.radius - 2)),
);

/// tv_textfield renders Material TextField/InputDecorator, which need a Material
/// ancestor, theme and the SDK's MaterialLocalizations. Without this, pressing Select
/// on a field throws "No Material widget found" inside the Fluent app.
class MaterialInputScope extends StatelessWidget {
  const MaterialInputScope({required this.palette, required this.child, super.key});
  final Palette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return m.Theme(
      data: m.ThemeData(
        brightness: p.dark ? Brightness.dark : Brightness.light,
        // Colours come from the palette's FlexColorScheme (material_ui types), copied into
        // the SDK ColorScheme that tv_textfield expects.
        colorScheme: (p.dark ? m.ColorScheme.dark : m.ColorScheme.light)(
          primary: p.scheme.primary,
          onPrimary: p.scheme.onPrimary,
          secondary: p.scheme.secondary,
          onSecondary: p.scheme.onSecondary,
          error: p.scheme.error,
          onError: p.scheme.onError,
          surface: p.surfaceRaised,
          onSurface: p.scheme.onSurface,
        ),
        hintColor: p.textSecondary,
        textTheme: m.TextTheme(
          bodyLarge: TextStyle(color: p.text, fontSize: 16),
          bodyMedium: TextStyle(color: p.text, fontSize: 16),
        ),
        textSelectionTheme: m.TextSelectionThemeData(cursorColor: p.accent),
      ),
      child: Localizations.override(
        context: context,
        delegates: const [_AnyLocaleMaterialLocalizations()],
        child: m.Material(type: m.MaterialType.transparency, child: child),
      ),
    );
  }
}

/// DefaultMaterialLocalizations only declares support for `en`, so with the app locale
/// zh_CN Localizations would drop it. Loading it for every locale is sufficient here.
class _AnyLocaleMaterialLocalizations extends LocalizationsDelegate<m.MaterialLocalizations> {
  const _AnyLocaleMaterialLocalizations();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<m.MaterialLocalizations> load(Locale locale) => SynchronousFuture(const m.DefaultMaterialLocalizations());
  @override
  bool shouldReload(_AnyLocaleMaterialLocalizations old) => false;
}
