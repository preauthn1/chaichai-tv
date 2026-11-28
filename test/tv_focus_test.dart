import 'package:chaichai_tv/app/theme.dart';
import 'package:chaichai_tv/app/ui/tv_widgets.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:android_tv_text_field/native_textfield_tv.dart';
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
  testWidgets('IME opens only on a matching release, and dismissing it restores the field', (t) async {
    final controller = NativeTextFieldController();
    final display = FocusNode();
    await t.pumpWidget(_wrap(TvField(label: '搜索', controller: controller, focusNode: display, autofocus: true)));
    await t.pumpAndSettle();
    expect(display.hasPrimaryFocus, true);
    await t.sendKeyDownEvent(LogicalKeyboardKey.select);
    await t.pump();
    expect(find.byType(EditableText), findsNothing);
    await t.sendKeyUpEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.byType(EditableText), findsOneWidget);
    await t.enterText(find.byType(EditableText), '电影');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(display.hasPrimaryFocus, true);
    expect(controller.text, '电影');
    await t.pumpWidget(const SizedBox());
    controller.dispose();
    display.dispose();
  });

  testWidgets('offscreen selection receives initial focus and returns focus to opener', (t) async {
    int? picked;
    final opener = FocusNode();
    await t.pumpWidget(
      _wrap(
        Builder(
          builder: (context) => TvButton(
            label: '选集',
            autofocus: true,
            focusNode: opener,
            onPressed: () async {
              picked = await pickTv<int>(context, title: '选集', selected: 96, options: [for (var i = 0; i < 100; i++) (i, '第 $i 集', null)]);
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('第 96 集').hitTestable(), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(picked, 96);
    expect(opener.hasPrimaryFocus, isTrue);
    await t.pumpWidget(const SizedBox());
    opener.dispose();
  });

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
