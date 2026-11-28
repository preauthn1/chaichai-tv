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
import '../features/servers/server_list_page.dart';
import '../features/settings/danmaku_sources_page.dart';
import '../features/settings/mihomo_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/tools_pages.dart';
import 'app_state.dart';
import 'services.dart';
import 'theme.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

GoRouter buildRouter(AppState app, Services svc) => GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: app.servers.active?.isLoggedIn == true ? '/home' : '/servers',
  routes: [
    ShellRoute(
      builder: (context, state, child) => AppShell(app: app, svc: svc, location: state.uri.path, child: child),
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
          path: '/home',
          builder: (c, s) => HomePage(app: app, svc: svc, initialTab: s.uri.queryParameters['tab']),
        ),
        GoRoute(
          path: '/library/:id',
          builder: (c, s) => LibraryPage(app: app, libraryId: s.pathParameters['id']!, title: s.uri.queryParameters['title'] ?? '', collection: false),
        ),
        GoRoute(
          path: '/collection/:id',
          builder: (c, s) => LibraryPage(app: app, libraryId: s.pathParameters['id']!, title: s.uri.queryParameters['title'] ?? '', collection: true),
        ),
        GoRoute(
          path: '/person/:id',
          builder: (c, s) => PersonPage(app: app, personId: s.pathParameters['id']!, name: s.uri.queryParameters['name'] ?? '', imageTag: s.uri.queryParameters['tag']),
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
      builder: (c, s) => PlayerPage(
        key: ValueKey('player-${s.pathParameters['id']}-${s.uri.queryParameters['t']}'),
        app: app,
        svc: svc,
        itemId: s.pathParameters['id']!,
        serverId: s.uri.queryParameters['server'],
        mediaSourceId: s.uri.queryParameters['source'],
        startTicks: int.tryParse(s.uri.queryParameters['start'] ?? ''),
        directUrl: s.uri.queryParameters['url'],
        title: s.uri.queryParameters['title'],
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
  Timer? _clock;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    widget.app.toasts.addListener(_onToast);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void didUpdateWidget(AppShell old) {
    super.didUpdateWidget(old);
    if (old.app != widget.app) {
      old.app.toasts.removeListener(_onToast);
      widget.app.toasts.addListener(_onToast);
    }
    if (old.location != widget.location) _reseatFocus(widget.location, 4);
  }

  @override
  void dispose() {
    widget.app.toasts.removeListener(_onToast);
    _clock?.cancel();
    super.dispose();
  }

  void _onToast() {
    final t = widget.app.toasts.value;
    if (t == null || !mounted) return;
    final ctx = rootNavigatorKey.currentContext ?? context;
    displayInfoBar(
      ctx,
      duration: const Duration(seconds: 4),
      builder: (c, close) => InfoBar(
        title: Text(t.message, maxLines: 3, overflow: TextOverflow.ellipsis),
        severity: t.error ? InfoBarSeverity.error : InfoBarSeverity.info,
      ),
    );
  }

  /// After a ShellRoute swap the new page's scope can hold focus with no focused
  /// control; give autofocus a few frames, then pick the first traversable node.
  void _reseatFocus(String location, int attempts) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.location != location) return;
      final f = FocusManager.instance.primaryFocus;
      final bare = f == null || f is FocusScopeNode || f.context == null;
      if (!bare) return;
      if (attempts > 0) return _reseatFocus(location, attempts - 1);
      final scope = FocusScope.of(context);
      final first = scope.traversalDescendants.where((n) => n.canRequestFocus && n.context != null && !n.skipTraversal).firstOrNull;
      first?.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.app.settings;
    final clock = s.s('ui.clock');
    final speed = s.s('ui.netSpeed') == 'always';
    final p = context.pal;
    return AppBackdrop(
      child: Stack(
        children: [
          Positioned.fill(child: widget.child),
          if (clock != 'off' || speed)
            Positioned(
              top: 14,
              right: Tv.safeH,
              child: IgnorePointer(
                child: Row(
                  children: [
                    if (speed) NetSpeedLabel(svc: widget.svc),
                    if (clock != 'off')
                      Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Text(
                          DateFormat(clock == 'hms' ? 'HH:mm:ss' : 'HH:mm').format(_now),
                          style: context.type.bodyStrong?.copyWith(color: p.text.withValues(alpha: .85), fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ValueListenableBuilder<int>(
            valueListenable: widget.svc.console.sessionCount,
            builder: (c, n, _) => n == 0
                ? const SizedBox.shrink()
                : Positioned(
                    bottom: 12,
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
    );
  }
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
  const ChaiChaiApp({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<ChaiChaiApp> createState() => _ChaiChaiAppState();
}

class _ChaiChaiAppState extends State<ChaiChaiApp> {
  late final GoRouter _router = buildRouter(widget.app, widget.svc);

  @override
  void initState() {
    super.initState();
    // Android starts in touch highlight mode, hiding focus rings until the first key.
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    widget.app.addListener(_rebuild);
    widget.svc.navigate = (loc) => _router.push(loc);
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.app.removeListener(_rebuild);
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
          shortcuts: {
            ...WidgetsApp.defaultShortcuts,
            const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
            const SingleActivator(LogicalKeyboardKey.gameButtonA): const ActivateIntent(),
          },
          builder: (context, child) => PaletteScope(
            palette: p,
            cardLevel: s.i('theme.cardSize'),
            focusBorder: s.b('theme.focusBorder'),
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
