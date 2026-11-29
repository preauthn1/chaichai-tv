import 'package:chaichai_tv/app/router.dart';
import 'package:chaichai_tv/app/services.dart';
import 'package:chaichai_tv/app/app_state.dart';
import 'package:chaichai_tv/app/ui/tv_widgets.dart';
import 'package:chaichai_tv/data/emby/server_config.dart';
import 'package:chaichai_tv/data/extra/icon_library.dart';
import 'package:chaichai_tv/data/store/memory_store.dart';
import 'package:chaichai_tv/data/store/server_store.dart';
import 'package:chaichai_tv/data/store/settings.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeIcons extends IconLibraryService {
  _FakeIcons(super.app);
  final loaded = <String>[];
  @override
  Future<IconLibrary> load(String url, {bool refresh = false, String? title}) async {
    loaded.add(url);
    return IconLibrary.parse(url, {
      'name': title,
      'icons': [
        {'name': 'Emby', 'url': 'https://icons.invalid/emby.png'},
        {'name': 'Jellyfin', 'url': 'https://icons.invalid/jellyfin.png'},
        {'name': '樱花', 'url': 'https://icons.invalid/sakura.png'},
      ],
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parses the shared icon-library format and drops bad entries', () {
    final lib = IconLibrary.parse('https://x.invalid/a.json', {
      'name': 'TFEL',
      'description': 'desc',
      'icons': [
        {'name': 'T', 'url': 'https://tfel.invalid/icons/T.PNG'},
        {'name': 'dup', 'url': 'https://tfel.invalid/icons/T.PNG'},
        {'name': 'bad', 'url': 'javascript:alert(1)'},
        {'url': 'https://tfel.invalid/icons/%E6%A8%B1.png'},
        'junk',
      ],
    });
    expect(lib.name, 'TFEL');
    expect(lib.icons.map((i) => i.name), ['T', '樱.png']);
    expect(lib.filter('t').length, 1);
    expect(() => IconLibrary.parse('u', {'icons': []}), throwsFormatException);
    expect(() => IconLibrary.parse('u', {'name': 'x'}), throwsFormatException);
    // A bare list is accepted too.
    expect(
      IconLibrary.parse('u', [
        {'name': 'a', 'url': 'http://h.invalid/a.png'},
      ]).icons.single.name,
      'a',
    );
  });

  test('custom libraries come after built-ins, deduplicated and validated', () async {
    SharedPreferences.setMockInitialValues({});
    final box = MemorySecretBox();
    final settings = await Settings.load(box);
    final store = ServerStore(settings, box);
    await store.load();
    final app = AppState(settings: settings, servers: store, memory: MemoryStore(settings), secrets: box);
    final svc = IconLibraryService(app);
    await settings.set('icons.libraries', '${builtinIconSources.first.url}\nftp://nope\n https://mine.invalid/icons.json \n');
    final s = svc.sources;
    expect(s.length, builtinIconSources.length + 1);
    expect(s.last.url, 'https://mine.invalid/icons.json');
    expect(s.last.note, '自定义');
  });

  testWidgets('remote: server menu → 更换图标 → pick icon → confirm sets it', (t) async {
    SharedPreferences.setMockInitialValues({});
    final box = MemorySecretBox();
    final settings = await Settings.load(box);
    await settings.set('ui.clock', 'off');
    final store = ServerStore(settings, box);
    await store.load();
    final server = ServerConfig(alias: '客厅', protocol: 'http', host: 'media.invalid', port: 8096);
    await store.upsert(server);
    final app = AppState(settings: settings, servers: store, memory: MemoryStore(settings), secrets: box);
    final icons = _FakeIcons(app);
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ChaiChaiApp(
        app: app,
        svc: Services(app, icons: icons),
      ),
    );
    await t.pumpAndSettle();
    // The list opens on the current server card, not on a header button.
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>()?.semanticLabel, '客厅');

    // Menu key on the server card opens the actions picker.
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pumpAndSettle();
    expect(find.text('更换图标'), findsOneWidget);
    await t.tap(find.text('更换图标'));
    await t.pumpAndSettle();
    expect(find.textContaining('更换图标 · 客厅'), findsOneWidget);
    expect(icons.loaded.single, builtinIconSources.first.url);
    expect(find.text('Jellyfin'), findsOneWidget);

    // Focus starts on the first library; Right moves into the content column.
    expect(find.text(builtinIconSources.first.title), findsWidgets);
    await t.tap(find.text('Jellyfin'));
    await t.pumpAndSettle();
    expect(find.textContaining('是否将图标「Jellyfin」'), findsOneWidget);
    // OK on the dialog's default (取消) must not apply.
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(store.byId(server.id)!.iconUrl, isNull);

    await t.tap(find.text('Jellyfin'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TvButton, '设置'));
    await t.pumpAndSettle();
    expect(store.byId(server.id)!.iconUrl, 'https://icons.invalid/jellyfin.png');
    // Back on the server list after applying.
    expect(find.text('服务器'), findsOneWidget);
    // InfoBar fades in after a short delay.
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('已更换「客厅」的图标'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pumpWidget(const SizedBox());
  });
}
