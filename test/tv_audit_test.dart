import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chaichai_tv/app/app_state.dart';
import 'package:chaichai_tv/app/redaction.dart';
import 'package:chaichai_tv/app/router.dart';
import 'package:chaichai_tv/app/ui/tv_widgets.dart';
import 'package:chaichai_tv/app/theme.dart';
import 'package:chaichai_tv/app/services.dart';
import 'package:chaichai_tv/data/emby/emby_client.dart';
import 'package:chaichai_tv/data/danmaku/danmaku_api.dart';
import 'package:chaichai_tv/data/emby/models.dart';
import 'package:chaichai_tv/data/emby/server_config.dart';
import 'package:chaichai_tv/data/store/memory_store.dart';
import 'package:chaichai_tv/data/store/server_store.dart';
import 'package:chaichai_tv/data/store/settings.dart';
import 'package:chaichai_tv/features/library/library_page.dart';
import 'package:chaichai_tv/features/detail/detail_page.dart';
import 'package:chaichai_tv/features/player/playback.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LoopbackHttp extends HttpOverrides {}

class _Media extends EmbyClient {
  _Media(ServerConfig server) : super(server: server, deviceId: 'tv', appVersion: '1');
  @override
  Future<PublicSystemInfo> publicInfo() async => PublicSystemInfo({});
  @override
  Future<MediaItem> item(String id) async => MediaItem({'Id': id, 'Name': '测试影片', 'Type': 'Movie'});
  @override
  Future<List<MediaItem>> similar(String id, {int limit = 16}) async => [];
  @override
  Future<List<MediaItem>> containingCollections(String id) async => [];
  Map<String, dynamic> playbackSource = {};
  final pages = <Completer<QueryResult>>[];
  @override
  Future<PlaybackInfo> playbackInfo(String itemId, Map<String, dynamic> body) async => PlaybackInfo({
    'MediaSources': [playbackSource],
  });
  @override
  Future<List<MediaItem>> views() async => [
    MediaItem({'Id': 'library', 'Name': '媒体库', 'Type': 'CollectionFolder'}),
  ];
  @override
  Future<List<MediaItem>> latest({String? parentId, int limit = 20}) async => [];
  @override
  Future<List<MediaItem>> favorites({int limit = 30}) async => [];
  @override
  Future<List<MediaItem>> resume({int limit = 20}) async => [];
  @override
  Future<QueryResult> items({
    String? parentId,
    LibrarySort sort = LibrarySort.dateAdded,
    String? includeTypes,
    String? filters,
    bool recursive = true,
    int start = 0,
    int limit = 60,
    String? genres,
    String? personIds,
    String? ids,
    String? searchTerm,
    String? years,
    bool includeSources = false,
  }) {
    final page = Completer<QueryResult>();
    pages.add(page);
    return page.future;
  }
}

class _App extends AppState {
  _App(Settings settings, ServerStore store, MemorySecretBox box, this.media) : super(settings: settings, servers: store, memory: MemoryStore(settings), secrets: box);
  final _Media media;
  @override
  EmbyClient get client => media;
  @override
  EmbyClient clientFor(ServerConfig s) => _Media(s);
}

Future<_App> _makeApp() async {
  SharedPreferences.setMockInitialValues({});
  final box = MemorySecretBox();
  final settings = await Settings.load(box);
  final store = ServerStore(settings, box);
  await store.load();
  final server = ServerConfig(alias: '家庭媒体库' * 12, protocol: 'https', host: 'media.invalid', port: 443, path: '1', userId: 'viewer', accessToken: DateTime.now().microsecondsSinceEpoch.toString());
  await store.upsert(server);
  await settings.set('ui.clock', 'off');
  return _App(settings, store, box, _Media(server));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('preserve explicit endpoint, account boundary and Jellyfin token spelling', () async {
    final app = await _makeApp();
    final c = EmbyClient(server: app.media.server, type: ServerType.jellyfin, deviceId: 'tv', appVersion: '1');
    expect(Endpoint.normalize('https', 'media.invalid:443/p', 8096, '').baseUrl, 'https://media.invalid:443/p/');
    expect(Endpoint.normalize('http', '::1', 8096, '').baseUrl, 'http://[::1]:8096/');
    expect(Endpoint.normalize('http', '[::1]:8096/p', 80, '').baseUrl, 'http://[::1]:8096/p/');
    for (final raw in ['https://media.invalid:443/1/emby/Videos/abc', '/1/emby/Videos/abc', 'Videos/abc']) {
      expect(c.resolve(raw), 'https://media.invalid:443/1/Videos/abc?ApiKey=${c.token}');
    }
    expect(c.mediaHeaders.keys, isNot(contains('X-Emby-Token')));
    for (final raw in ['https://cdn.invalid/stream', 'https://media.invalid/10/stream', 'http://media.invalid/1/stream']) {
      expect(c.resolve(raw), raw);
    }
    c.close();
    app.media.close();
  });

  test('runtime secrets migrate once and diagnostics mask every occurrence', () async {
    final value = DateTime.now().microsecondsSinceEpoch.toString();
    SharedPreferences.setMockInitialValues({
      'mihomo.sub': value,
      'mihomo.yaml': value,
      'b.trakt.token': jsonEncode({'access_token': value}),
    });
    final box = MemorySecretBox();
    final settings = await Settings.load(box);
    for (final key in ['mihomo.sub', 'mihomo.yaml', 'b.trakt.token']) {
      expect(settings.prefs.containsKey(key), isFalse);
      expect(await box.read(key), contains(value));
    }
    final next = await Settings.load(box);
    expect(next.privateValue('mihomo.sub'), value);
    final msg = 'api_key=$value&ApiKey=$value X-Emby-Token: $value Token="$value", Authorization: Bearer $value https://user:$value@media.invalid/';
    expect(redactCredentials(msg), isNot(contains(value)));
  });

  test('a metadata-only backup preserves an existing account only at its saved endpoint', () async {
    final app = await _makeApp();
    final metadata = app.servers.export().single;
    final before = app.servers.active!.accessToken;
    await app.servers.import([
      {...metadata, 'alias': '客厅'},
    ]);
    expect(app.servers.active!.accessToken, before);
    expect(app.servers.active!.isLoggedIn, true);
    await app.servers.import([
      {...metadata, 'host': 'replacement.invalid'},
    ]);
    expect(app.servers.active!.isLoggedIn, false);
    expect(app.servers.active!.password, isEmpty);
  });

  test('proxy and playback choices honor user scope and server capabilities', () async {
    final app = await _makeApp();
    await app.settings.set('net.mode', 'mihomo');
    expect(() => appHttpClient(trustAll: false, proxy: app.proxyForServer(app.media.server)), throwsStateError);
    expect(app.proxyForServer(app.media.server.copyWith(directOnly: true)), isNull);
    await app.settings.set('proxy.scope', 'external');
    expect(app.proxyForServer(app.media.server), isNull);
    final item = MediaItem({'Id': 'movie'});
    for (final (direct, stream, method) in [(true, false, 'DirectPlay'), (false, true, 'DirectStream'), (false, false, 'Transcode')]) {
      app.media.playbackSource = {'Id': 'source', 'SupportsDirectPlay': direct, 'SupportsDirectStream': stream, 'DirectStreamUrl': 'https://cdn.invalid/stream'};
      final plan = await resolvePlayback(app.media, item, app.settings, source: MediaSource({'Id': 'source'}));
      expect(plan.method, method);
      expect(plan.headers.keys, ['User-Agent']);
    }
    app.media.close();
  });

  test('generated SOCKS configuration honors the LAN switch and keeps credentials runtime-only', () async {
    final app = await _makeApp();
    final svc = Services(app);
    const channel = MethodChannel('io.chaichai.tv/mihomo');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final configs = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'start') configs.add(call.arguments as Map);
      return {'running': false};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await app.settings.setMany({'net.mode': 'proxy', 'proxy.protocol': 'socks5', 'proxy.host': 'upstream.invalid'});
    await svc.mihomo.start();
    await app.settings.set('proxy.bypassLan', false);
    await svc.mihomo.start();
    expect(configs.first['yaml'], contains('192.168.0.0/16,DIRECT'));
    expect(configs.last['yaml'], isNot(contains('192.168.0.0/16,DIRECT')));
    expect(configs.last['yaml'], contains('type: socks5'));
    expect(configs.last['proxyPass'], isNot(equals(configs.first['proxyPass'])));
    expect(configs.last['yaml'], isNot(contains(configs.last['proxyPass'])));
    await svc.shutdown();
  });

  test('phone pairs with the TV, edits a registry setting and loses access on revocation', () async {
    final app = await _makeApp();
    final svc = Services(app);
    final console = svc.console;
    final client = _LoopbackHttp().createHttpClient(null)..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await svc.shutdown();
    });
    await console.start(bindAddress: '127.0.0.1');
    final qr = Uri.parse(console.pairingUrl!);
    String? session;
    Future<(int, String)> request(String method, String path, [Object? data]) async {
      final req = await client.openUrl(method, qr.resolve(path));
      if (session != null) req.headers.set('authorization', 'Bearer $session');
      if (data != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(data));
      }
      final response = await req.close();
      return (response.statusCode, await utf8.decoder.bind(response).join());
    }

    final (status, body) = await request('POST', '/pair', {'code': Uri.splitQueryString(qr.fragment)['pair']});
    expect(status, 200);
    session = (jsonDecode(body) as Map)['session'] as String;
    final (saved, state) = await request('PUT', '/api/settings', {
      'values': {'dlna.name': '客厅屏幕'},
    });
    expect(saved, 200);
    expect(app.settings.s('dlna.name'), '客厅屏幕');
    expect(state, isNot(contains(app.media.token)));
    expect(console.sessionCount.value, 1);
    console.revokeAll();
    expect((await request('GET', '/api/state')).$1, 401);
    expect(console.sessionCount.value, 0);
  });

  test('danmaku matching only sends the file name of signed media', () {
    final filename = danmakuFileName(path: 'https://media.invalid/dir/video.mkv?sign=temporary#section', name: 'title');
    expect(filename, 'video.mkv');
  });

  for (final (size, density) in [(const Size(1920, 1080), 2.0), (const Size(1280, 720), 1.0), (const Size(3840, 2160), 2.0), (const Size(3840, 2160), 3.0)]) {
    testWidgets('home Back and focus on ${size.width} × ${size.height} @$density', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = density;
      addTearDown(t.view.reset);
      final app = await _makeApp();
      await t.pumpWidget(ChaiChaiApp(app: app, svc: Services(app)));
      await t.pumpAndSettle();
      final focus = FocusManager.instance.primaryFocus;
      expect(focus, isNot(isA<FocusScopeNode>()));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('退出柴柴TV？'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('退出柴柴TV？'), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      app.media.close();
    });
  }

  testWidgets('detail regains its Play button after the player route was replaced for the next episode', (t) async {
    final app = await _makeApp();
    final svc = Services(app);
    final shell = GlobalKey<NavigatorState>();
    final root = GlobalKey<NavigatorState>();
    final router = GoRouter(
      navigatorKey: root,
      observers: [svc.rootRoutes],
      initialLocation: '/detail',
      routes: [
        ShellRoute(
          navigatorKey: shell,
          builder: (_, _, w) => w,
          routes: [
            GoRoute(
              path: '/detail',
              builder: (_, _) => DetailPage(app: app, svc: svc, itemId: 'a'),
            ),
          ],
        ),
        GoRoute(
          path: '/player/:id',
          builder: (_, state) => TvButton(label: '下一集', autofocus: true, onPressed: () {}),
        ),
      ],
    );
    addTearDown(router.dispose);
    await t.pumpWidget(
      PaletteScope(
        palette: app.palette,
        cardLevel: 1,
        focusBorder: true,
        child: FluentApp.router(theme: buildFluentTheme(app.palette), routerConfig: router),
      ),
    );
    await t.pumpAndSettle();
    final launcher = FocusManager.instance.primaryFocus;
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.text('下一集'), findsOneWidget);
    router.pushReplacement('/player/b');
    await t.pumpAndSettle();
    router.pop();
    await t.pumpAndSettle();
    expect(find.text('播放'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, same(launcher));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the settings route restores and Back returns to the home root', (t) async {
    final app = await _makeApp();
    await t.pumpWidget(ChaiChaiApp(app: app, svc: Services(app)));
    await t.pumpAndSettle();
    GoRouter.of(rootNavigatorKey.currentContext!).push('/settings');
    await t.pumpAndSettle();
    await t.restartAndRestore();
    await t.pumpAndSettle();
    expect(find.text('常规'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('退出柴柴TV？'), findsNothing);
    expect(find.text('常规'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('deleting the last server from the phone focuses Add on the TV', (t) async {
    final app = await _makeApp();
    await t.pumpWidget(ChaiChaiApp(app: app, svc: Services(app)));
    await t.pumpAndSettle();
    GoRouter.of(rootNavigatorKey.currentContext!).go('/servers');
    await t.pumpAndSettle();
    await app.servers.remove(app.media.server.id);
    await t.pumpAndSettle();
    final button = t.widget<TvButton>(find.widgetWithText(TvButton, '添加服务器'));
    expect(button.focusNode?.hasPrimaryFocus, true);
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.text('服务器地址'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('actual settings rows activate on release, root picker Back returns to its row', (t) async {
    final app = await _makeApp();
    final svc = Services(app);
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChaiChaiApp(app: app, svc: svc));
    await t.pumpAndSettle();
    final router = GoRouter.of(rootNavigatorKey.currentContext!);
    router.push('/settings');
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.select);
    await t.pump();
    expect(find.text('常规'), findsOneWidget);
    await t.sendKeyUpEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    final row = FocusManager.instance.primaryFocus;
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.text('亮色'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('退出柴柴TV？'), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(row));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('常规'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    app.media.close();
  });

  testWidgets('changing a filter during an outstanding page load keeps the new items', (t) async {
    final app = await _makeApp();
    await t.pumpWidget(ChaiChaiApp(app: app, svc: Services(app)));
    await t.pumpAndSettle();
    GoRouter.of(rootNavigatorKey.currentContext!).push('/library/library');
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(LibraryPage), findsOneWidget);
    expect(app.media.pages.length, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(app.media.pages.length, 2);
    app.media.pages.last.complete(
      QueryResult.of([
        MediaItem({'Id': 'new', 'Name': '筛选结果'}),
      ]),
    );
    app.media.pages.first.complete(
      QueryResult.of([
        MediaItem({'Id': 'old', 'Name': '旧结果'}),
      ]),
    );
    await t.pumpAndSettle();
    expect(find.text('筛选结果'), findsWidgets);
    expect(find.text('旧结果'), findsNothing);
    await t.pumpWidget(const SizedBox());
    app.media.close();
  });
}
