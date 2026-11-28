import 'package:chaichai_tv/app/theme.dart';
import 'package:chaichai_tv/app/ui/tv_widgets.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) {
  final p = Palette.resolve(preset: ThemePreset.values.first, darkStyle: DarkStyle.values.first, lightStyle: LightStyle.values.first, glow: GlowPosition.values.first);
  return PaletteScope(
    palette: p,
    cardLevel: 1,
    focusBorder: true,
    child: FluentApp(
      theme: buildFluentTheme(p),
      home: ScaffoldPage(content: child),
    ),
  );
}

void main() {
  testWidgets('OK key-up after a dialog opens on key-down does not pick the first option', (t) async {
    String? picked = 'none';
    var opened = false;
    await t.pumpWidget(
      _wrap(
        Builder(
          builder: (c) => Focus(
            autofocus: true,
            // Like settings_ui tiles: activate on key-down.
            onKeyEvent: (n, e) {
              if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.select && !opened) {
                opened = true;
                pickTv<String>(c, title: 't', options: const [('a', 'A', null), ('b', 'B', null)]).then((v) => picked = v);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: const SizedBox(width: 10, height: 10),
          ),
        ),
      ),
    );
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    await t.sendKeyUpEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.text('B'), findsOneWidget, reason: 'picker must stay open');
    expect(picked, 'none');
    // A full press inside the picker still selects.
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(picked, 'a');
  });
}
