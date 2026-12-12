import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart' as m;

import '../features/aggregate/aggregate_page.dart';
import '../features/detail/detail_page.dart';
import '../features/home/home_page.dart';
import '../features/library/library_page.dart';
import '../features/livetv/livetv_page.dart';
import '../features/person/person_page.dart';
import '../features/phone_config/phone_page.dart';
import '../features/player/player_page.dart';
import '../features/servers/server_edit_page.dart';
import '../features/servers/server_icon_page.dart';
import '../features/servers/server_list_page.dart';
import '../features/settings/danmaku_sources_page.dart';
import '../features/settings/mihomo_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/tools_pages.dart';
import 'app_state.dart';
import 'services.dart';
import 'theme.dart';
import 'ui/tv_widgets.dart' show confirmTv;

final rootNavigatorKey = GlobalKey<NavigatorState>();

GoRouter buildRouter(AppState app, Services svc) => GoRouter(
  navigatorKey: rootNavigatorKey,
  observers: [svc.rootRoutes],
  restorationScopeId: 'navigation',
  initialLocation: app.servers.active?.isLoggedIn == true ? '/home' : '/servers',
  routes: [
    ShellRoute(
      restorationScopeId: 'browse',
      pageBuilder: (context, state, child) => NoTransitionPage(
        key: state.pageKey,
        restorationId: 'tv-shell',
        child: AppShell(app: app, svc: svc, location: state.uri.path, child: child),
      ),
      routes: [
        GoRoute(
          path: '/servers',
          builder: (c, s) => ServerListPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/servers/add',
          builder: (c, s) => ServerEditPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/servers/edit/:id',
          builder: (c, s) => ServerEditPage(app: app, svc: svc, serverId: s.pathParameters['id']),
        ),
        GoRoute(
          path: '/servers/icon/:id',
          builder: (c, s) => ServerIconPage(app: app, svc: svc, serverId: s.pathParameters['id']!),
        ),
        GoRoute(
          path: '/home',
          builder: (c, s) => HomePage(key: ValueKey('${app.servers.activeId}|${s.uri}'), app: app, svc: svc, initialQuery: s.uri.queryParameters['q'], initialTab: s.uri.queryParameters['tab']),
        ),
        GoRoute(
          path: '/library/:id',
          builder: (c, s) => LibraryPage(app: app, libraryId: s.pathParameters['id']!, title: s.uri.queryParameters['title'] ?? '', collection: false, serverId: s.uri.queryParameters['server']),
        ),
        GoRoute(
          path: '/collection/:id',
          builder: (c, s) => LibraryPage(app: app, libraryId: s.pathParameters['id']!, title: s.uri.queryParameters['title'] ?? '', collection: true, serverId: s.uri.queryParameters['server']),
        ),
        GoRoute(
          path: '/person/:id',
          builder: (c, s) =>
              PersonPage(app: app, personId: s.pathParameters['id']!, name: s.uri.queryParameters['name'] ?? '', imageTag: s.uri.queryParameters['tag'], serverId: s.uri.queryParameters['server']),
        ),
        GoRoute(
          path: '/detail/:id',
          builder: (c, s) => DetailPage(
            key: ValueKey('detail-${s.pathParameters['id']}-${s.uri.queryParameters['server']}'),
            app: app,
            svc: svc,
            itemId: s.pathParameters['id']!,
            episodeId: s.uri.queryParameters['episodeId'],
            serverId: s.uri.queryParameters['server'],
            preselectSourceId: s.uri.queryParameters['source'],
          ),
        ),
        GoRoute(
          path: '/aggregate',
          builder: (c, s) => AggregatePage(app: app, svc: svc, initialQuery: s.uri.queryParameters['q']),
        ),
        GoRoute(
          path: '/livetv',
          builder: (c, s) => LiveTvPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/settings',
          builder: (c, s) => SettingsPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/settings/danmaku-sources',
          builder: (c, s) => DanmakuSourcesPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/settings/mihomo',
          builder: (c, s) => MihomoPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/settings/fonts',
          builder: (c, s) => FontsPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/settings/backup',
          builder: (c, s) => BackupPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/settings/trakt',
          builder: (c, s) => TraktPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/settings/about',
          builder: (c, s) => AboutPage(app: app, svc: svc),
        ),
        GoRoute(
          path: '/settings/s/:section',
          builder: (c, s) => SettingsSectionPage(app: app, svc: svc, section: s.pathParameters['section']!),
        ),
        GoRoute(
          path: '/phone',
          builder: (c, s) => PhonePage(app: app, svc: svc, purpose: s.uri.queryParameters['purpose']),
        ),
      ],
    ),
    // Player is full-screen, outside the shell's overlays.
    GoRoute(
      path: '/player/:id',
      parentNavigatorKey: rootNavigatorKey,
      redirect: (_, state) {
        if (['dlna', 'url'].contains(state.pathParameters['id']) && svc.pushed(state.uri.queryParameters['t']) == null) {
          return app.servers.active?.isLoggedIn == true ? '/home' : '/servers';
        }
        return null;
      },
      builder: (c, s) => PlayerPage(
        key: ValueKey('player-${s.pathParameters['id']}-${s.uri.queryParameters['t']}'),
        app: app,
        svc: svc,
        itemId: s.pathParameters['id']!,
        serverId: s.uri.queryParameters['server'],
        mediaSourceId: s.uri.queryParameters['source'],
        entryId: s.uri.queryParameters['t'],
        startTicks: int.tryParse(s.uri.queryParameters['start'] ?? ''),
        directUrl: svc.pushed(s.uri.queryParameters['t'])?.url,
        title: svc.pushed(s.uri.queryParameters['t'])?.title,
      ),
    ),
  ],
);

/// Shell around every non-player page: backdrop, toasts, clock / network-speed overlay,
/// console-session indicator, and focus re-seating after route changes.
class AppShell extends StatefulWidget {
  const AppShell({required this.app, required this.svc, required this.location, required this.child, super.key});
  final AppState app;
  final Services svc;
  final String location;
  final Widget child;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _scope = FocusScopeNode(debugLabel: '浏览页面');
  bool _focusCheckPending = false;
  late String _overlayKey;

  @override
  void initState() {
    super.initState();
    _overlayKey = _currentOverlayKey;
    widget.app.settings.addListener(_onSettings);
    widget.app.toasts.addListener(_onToast);
    FocusManager.instance.addListener(_checkFocus);
    _checkFocus();
  }

  @override
  void didUpdateWidget(AppShell old) {
    super.didUpdateWidget(old);
    if (old.app != widget.app) {
      old.app.settings.removeListener(_onSettings);
      widget.app.settings.addListener(_onSettings);
      old.app.toasts.removeListener(_onToast);
      widget.app.toasts.addListener(_onToast);
    }
    if (old.location != widget.location) _checkFocus();
  }

  @override
  void dispose() {
    widget.app.settings.removeListener(_onSettings);
    widget.app.toasts.removeListener(_onToast);
    FocusManager.instance.removeListener(_checkFocus);
    _scope.dispose();
    super.dispose();
  }

  String get _currentOverlayKey {
    final s = widget.app.settings;
    return '${s.s('ui.clock')}|${s.s('ui.netSpeed')}|${s.s('ui.netSpeedPos')}';
  }

  /// Settings writes are frequent (phone sliders, playback memory). The shell only owns
  /// clock/net-speed overlays, so rebuilding its full routed child for every write janks TV UI.
  void _onSettings() {
    final next = _currentOverlayKey;
    if (next == _overlayKey || !mounted) return;
    _overlayKey = next;
    setState(() {});
  }

  void _onToast() {
    final t = widget.app.toasts.value;
    if (t == null || !mounted) return;
    // The shell's context is inside a route, hence inside the root navigator's overlay.
    // Skip when the shell is being torn down (e.g. right after its route was popped).
    if (Overlay.maybeOf(context, rootOverlay: true) == null) return;
    final ctx = context;
    displayInfoBar(
      ctx,
      duration: const Duration(seconds: 4),
      builder: (c, close) => InfoBar(
        title: Text(t.message, maxLines: 3, overflow: TextOverflow.ellipsis),
        severity: t.error ? InfoBarSeverity.error : InfoBarSeverity.info,
      ),
    );
  }

  void _checkFocus() {
    if (_focusCheckPending) return;
    _focusCheckPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusCheckPending = false;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final focus = FocusManager.instance.primaryFocus;
      if (focus != null && focus is! FocusScopeNode && focus.context != null) return;
      for (final node in _scope.traversalDescendants) {
        final c = node.context;
        if (node is FocusScopeNode || c == null || node.skipTraversal || !node.canRequestFocus || ModalRoute.of(c)?.isCurrent != true) continue;
        node.requestFocus();
        break;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.app.settings;
    final clock = s.s('ui.clock');
    final speed = s.s('ui.netSpeed') == 'always';
    final p = context.pal;
    final safe = Tv.overscan(context);
    return AppBackdrop(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: safe.left - Tv.safeH, vertical: safe.top - Tv.safeV),
        child: Stack(
          children: [
            Positioned.fill(
              top: clock != 'off' || speed ? 26 : 0,
              child: FocusScope(node: _scope, child: widget.child),
            ),
            if (clock != 'off' || speed)
              Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.only(top: Tv.safeV, right: Tv.safeH),
                  child: IgnorePointer(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (speed && s.s('ui.netSpeedPos') == 'top_right') NetSpeedLabel(svc: widget.svc),
                        if (clock != 'off')
                          Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: _Clock(key: ValueKey(clock), seconds: clock == 'hms'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            if (speed && s.s('ui.netSpeedPos') != 'top_right')
              Align(
                alignment: s.s('ui.netSpeedPos') == 'top_center' ? Alignment.topCenter : Alignment.bottomRight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Tv.safeH, vertical: Tv.safeV),
                  child: NetSpeedLabel(svc: widget.svc),
                ),
              ),
            ValueListenableBuilder<int>(
              valueListenable: widget.svc.console.sessionCount,
              builder: (c, n, _) => n == 0
                  ? const SizedBox.shrink()
                  : Positioned(
                      bottom: Tv.safeV,
                      right: Tv.safeH,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: p.surface.withValues(alpha: .9),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: p.stroke),
                          ),
                          child: Text('手机已连接 $n', style: context.type.caption),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Clock extends StatefulWidget {
  const _Clock({required this.seconds, super.key});
  final bool seconds;
  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  Timer? _timer;
  DateTime _now = DateTime.now();
  void _schedule() {
    final period = widget.seconds ? 1000 : 60000;
    _timer = Timer(Duration(milliseconds: period - _now.millisecondsSinceEpoch % period), () {
      setState(() => _now = DateTime.now());
      _schedule();
    });
  }

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(DateFormat(widget.seconds ? 'HH:mm:ss' : 'HH:mm').format(_now), style: context.type.bodyStrong?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]));
}

class NetSpeedLabel extends StatelessWidget {
  const NetSpeedLabel({required this.svc, super.key});
  final Services svc;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: svc.netSpeed.bytesPerSecond,
    builder: (c, v, _) {
      final s = v >= 1048576 ? '${(v / 1048576).toStringAsFixed(1)} MB/s' : '${(v / 1024).toStringAsFixed(0)} KB/s';
      return Text(s, style: context.type.caption?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]));
    },
  );
}

/// Root widget.
class ChaiChaiApp extends StatefulWidget {
  const ChaiChaiApp({required this.app, this.svc, super.key});
  final AppState app;
  final Services? svc;
  @override
  State<ChaiChaiApp> createState() => _ChaiChaiAppState();
}

class _ChaiChaiAppState extends State<ChaiChaiApp> {
  late final Services _services = widget.svc ?? Services(widget.app);
  late final GoRouter _router = buildRouter(widget.app, _services);
  late String _appearanceKey;

  @override
  void initState() {
    super.initState();
    // Android starts in touch highlight mode, hiding focus rings until the first key.
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    _appearanceKey = _currentAppearanceKey;
    widget.app.settings.addListener(_onAppearanceSettings);
    _services.update.available.addListener(_onUpdateFound);
    if (widget.svc == null) unawaited(_services.start());
    _services.navigate = (loc) {
      if (loc.startsWith('/home')) {
        _router.go(loc);
      } else if (loc.startsWith('/player/') && _router.state.uri.path.startsWith('/player/')) {
        _router.pushReplacement(loc);
      } else {
        _router.push(loc);
      }
    };
  }

  String get _currentAppearanceKey {
    final s = widget.app.settings;
    return [
      s.s('theme.preset'),
      s.s('theme.dark'),
      s.s('theme.light'),
      s.s('theme.glow'),
      s.b('theme.accentFollows'),
      s.i('theme.cardSize'),
      s.b('theme.focusBorder'),
      s.s('ui.resolutionLabel'),
    ].join('|');
  }

  /// Rebuilding FluentApp invalidates every routed page. Restrict it to changes that actually
  /// alter inherited theme/card/display values; server, player and phone updates own their pages.
  void _onAppearanceSettings() {
    final next = _currentAppearanceKey;
    if (next == _appearanceKey || !mounted) return;
    _appearanceKey = next;
    setState(() {});
  }

  String? _promptedFor;

  /// A newer build was found (startup check or phone console): offer it once, from anywhere
  /// except the player. The dialog defaults to "later" so a stray OK never interrupts.
  void _onUpdateFound() {
    final info = _services.update.available.value;
    if (info == null || _promptedFor == info.label || info.apkUrl == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final ctx = rootNavigatorKey.currentContext;
      if (!mounted || ctx == null || _router.state.uri.path.startsWith('/player/') || _services.update.busy) return;
      _promptedFor = info.label;
      final go = await confirmTv(ctx, '发现新版本 ${info.label}', info.notes.isEmpty ? '是否现在下载并安装？设置和登录都会保留。' : '${info.notes}\n\n是否现在下载并安装？设置和登录都会保留。', ok: '立即更新');
      if (!go || !mounted) return;
      _router.push('/settings/about');
      try {
        widget.app.toast(await _services.update.downloadAndInstall(info));
      } catch (e) {
        widget.app.toast('$e', error: true);
      }
    });
  }

  @override
  void dispose() {
    _services.update.available.removeListener(_onUpdateFound);
    widget.app.settings.removeListener(_onAppearanceSettings);
    _services.navigate = null;
    if (widget.svc == null) unawaited(_services.shutdown().whenComplete(widget.app.dispose));
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.app.palette;
    final s = widget.app.settings;
    return PaletteScope(
      palette: p,
      cardLevel: s.i('theme.cardSize'),
      focusBorder: s.b('theme.focusBorder'),
      resolutionStyle: s.s('ui.resolutionLabel'),
      // fluent_ui picks up an ancestor Material Theme instead of synthesising one, so
      // Material-based widgets inside the app share the FlexColorScheme theme.
      child: m.Theme(
        data: buildMaterialTheme(p),
        child: FluentApp.router(
          title: '柴柴TV',
          debugShowCheckedModeBanner: false,
          theme: buildFluentTheme(p),
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: FluentLocalizations.localizationsDelegates,
          routerConfig: _router,
          restorationScopeId: 'chaichai',
          shortcuts: {
            ...WidgetsApp.defaultShortcuts,
            const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
            const SingleActivator(LogicalKeyboardKey.gameButtonA): const ActivateIntent(),
          },
          builder: (context, child) => PaletteScope(
            palette: p,
            cardLevel: s.i('theme.cardSize'),
            focusBorder: s.b('theme.focusBorder'),
            resolutionStyle: s.s('ui.resolutionLabel'),
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
              child: child!,
            ),
          ),
        ),
      ),
    );
  }
}
