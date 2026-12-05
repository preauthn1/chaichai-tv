import 'package:chaichai_tv/app/app_state.dart';
import 'package:chaichai_tv/app/router.dart';
import 'package:chaichai_tv/app/services.dart';
import 'package:chaichai_tv/app/ui/tv_widgets.dart';
import 'package:chaichai_tv/data/store/memory_store.dart';
import 'package:chaichai_tv/data/store/server_store.dart';
import 'package:chaichai_tv/data/store/settings.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

String? _focusedButton() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvButton>()?.label;

void main() {
  for (final route in ['/settings', '/settings/s/playback']) {
    testWidgets('$route: Up from the first row reaches the header buttons', (t) async {
      SharedPreferences.setMockInitialValues({});
      final box = MemorySecretBox();
      final settings = await Settings.load(box);
      await settings.set('ui.clock', 'off');
      final store = ServerStore(settings, box);
      await store.load();
      final app = AppState(settings: settings, servers: store, memory: MemoryStore(settings), secrets: box);
      t.view.physicalSize = const Size(1920, 1080);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChaiChaiApp(app: app, svc: Services(app)));
      await t.pumpAndSettle();
      GoRouter.of(rootNavigatorKey.currentContext!).push(route);
      await t.pumpAndSettle();
      expect(_focusedButton(), isNull, reason: 'starts on the first settings row');

      final labels = <String?>[];
      for (var i = 0; i < 3 && !labels.contains('用手机设置'); i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pumpAndSettle();
        labels.add(_focusedButton());
        if (_focusedButton() == '恢复默认') {
          await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await t.pumpAndSettle();
          labels.add(_focusedButton());
        }
      }
      expect(labels, contains('用手机设置'));
      // OK opens the phone page.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(GoRouter.of(rootNavigatorKey.currentContext!).state.uri.path, '/phone');
      await t.pumpWidget(const SizedBox());
    });
  }
}
