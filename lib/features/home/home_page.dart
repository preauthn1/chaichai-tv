import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import '../common/media_card.dart';
import '../search/search_view.dart';
import 'home_data.dart';

enum HomeTab { media, favorites, history, search }

/// Home: top bar, focus backdrop, then per-tab content.
class HomePage extends StatefulWidget {
  const HomePage({required this.app, required this.svc, this.initialTab, this.initialQuery, super.key});
  final AppState app;
  final Services svc;
  final String? initialTab, initialQuery;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late HomeTab _tab = HomeTab.values.where((t) => t.name == widget.initialTab).firstOrNull ?? HomeTab.media;
  HomeData? _data;
  String? _error;
  bool _loading = true;
  int _generation = 0;

  /// Focused card for the backdrop. A notifier, not state: D-Pad moves must not rebuild the
  /// rows. Debounced so holding a direction does not decode a backdrop per card.
  final _focused = ValueNotifier<MediaItem?>(null);
  Timer? _focusDebounce;
  final _scroll = ScrollController();
  final _tabNodes = {for (final t in HomeTab.values) t: FocusNode(debugLabel: 'tab-${t.name}')};

  AppState get app => widget.app;
  EmbyClient? get client => app.client;

  @override
  void initState() {
    super.initState();
    _account = (client?.server.id, client?.userId);
    app.servers.addListener(_onServer);
    _homeSettings = _dataSettings;
    app.settings.addListener(_settingsChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    app.servers.removeListener(_onServer);
    app.settings.removeListener(_settingsChanged);
    _focusDebounce?.cancel();
    _focused.dispose();
    _scroll.dispose();
    for (final n in _tabNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  late (String?, String?) _account;
  void _onServer() {
    final next = (client?.server.id, client?.userId);
    if (next == _account) return;
    _account = next;
    setState(() {
      _data = null;
      _focused.value = null;
      _error = null;
      _loading = true;
    });
    unawaited(_load());
  }

  late String _homeSettings;
  String get _dataSettings =>
      ['home.latestLimit', 'home.unplayedOnly', 'home.followLibrarySort', 'home.resume', 'home.favorites', 'home.latestPerLibrary', 'library.defaultSort'].map(app.settings.s).join('|');
  void _settingsChanged() {
    if (_dataSettings != _homeSettings) {
      _homeSettings = _dataSettings;
      unawaited(_load(force: true));
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _load({bool force = false}) async {
    if (!mounted) return;
    final generation = ++_generation;
    final c = client;
    if (c == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && client == null) context.go('/servers');
      });
      return;
    }
    final cacheKey = 'home:${c.server.id}/${c.userId}';
    final cached = app.homeCache[cacheKey];
    if (!force && cached is HomeData) {
      setState(() {
        _data = cached;
        _loading = false;
      });
    } else if (_data == null) {
      final snap = app.settings.b('home.snapshotCache') ? HomeData.fromSnapshot(app.settings.blob<Map>('home.snapshot.${c.server.id}'), userId: c.userId) : null;
      if (snap != null) {
        setState(() {
          _data = snap;
          _loading = false;
        });
      }
    }
    try {
      final d = await HomeData.load(c, app.settings);
      if (!mounted || generation != _generation || client?.server.id != c.server.id) return;
      app.homeCache[cacheKey] = d;
      if (app.settings.b('home.snapshotCache')) unawaited(app.settings.setBlob('home.snapshot.${c.server.id}', d.toSnapshot(userId: c.userId), maxBytes: 512 * 1024));
      setState(() {
        _data = d;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _openItem(MediaItem i) {
    final c = client!;
    if (i.type == 'CollectionFolder' || i.type == 'UserView' || i.collectionType != null) {
      if (i.collectionType == 'livetv') {
        context.push('/livetv');
        return;
      }
      context.push('/library/${i.id}?title=${Uri.encodeComponent(i.name)}');
    } else if (i.isBoxSet) {
      context.push('/collection/${i.id}?title=${Uri.encodeComponent(i.name)}');
    } else if (i.isPerson) {
      context.push('/person/${i.id}?name=${Uri.encodeComponent(i.name)}&tag=${i.imageTags['Primary'] ?? ''}');
    } else if (i.isEpisode && i.seriesId != null) {
      context.push('/detail/${i.seriesId}?episodeId=${i.id}&server=${c.server.id}');
    } else {
      context.push('/detail/${i.id}?server=${c.server.id}');
    }
  }

  Future<void> _play(MediaItem i) async {
    final start = i.userData?.playbackPositionTicks ?? 0;
    await context.push('/player/${i.id}?server=${client!.server.id}&start=$start&t=${DateTime.now().millisecondsSinceEpoch}');
    if (mounted) await _load(force: true);
  }

  Future<void> _itemMenu(MediaItem i) async {
    final c = client!;
    final fav = i.userData?.isFavorite == true, played = i.userData?.played == true;
    final r = await pickTv<String>(
      context,
      title: i.cardTitle,
      options: [
        if (i.isPlayable) ('play', '播放', null),
        ('detail', '详情', null),
        ('fav', fav ? '取消收藏' : '收藏', null),
        ('played', played ? '标记为未观看' : '标记为已观看', null),
        if ((i.userData?.playbackPositionTicks ?? 0) > 0) ('hide', '从继续观看移除', null),
      ],
    );
    try {
      switch (r) {
        case 'play':
          _play(i);
        case 'detail':
          _openItem(i);
        case 'fav':
          await c.setFavorite(i.id, !fav);
          await _load(force: true);
        case 'played':
          await c.setPlayed(i.id, !played);
          await _load(force: true);
        case 'hide':
          await c.hideFromResume(i.id);
          await _load(force: true);
      }
    } catch (e) {
      app.toast('$e', error: true);
    }
  }

  Future<void> _switchServer() async {
    final list = app.servers.servers;
    final r = await pickTv<String>(
      context,
      title: '切换服务器',
      selected: app.servers.activeId,
      options: [
        for (final s in list) (s.id, s.title, s.isLoggedIn ? s.displayAddress : '未登录'),
        if (app.settings.b('aggregate.entry') && list.length > 1) ('@aggregate', '聚合视界', '跨服务器搜索与浏览'),
        ('@list', '服务器列表', '添加、编辑、切换线路'),
      ],
    );
    if (!mounted || r == null) return;
    if (r == '@aggregate') {
      context.push('/aggregate');
      return;
    }
    if (r == '@list') return context.go('/servers');
    final s = app.servers.byId(r)!;
    if (!s.isLoggedIn) return context.go('/servers');
    await app.switchServer(r);
    if (!mounted) return;
    setState(() {
      _data = null;
      _loading = true;
    });
    await _load();
  }

  KeyEventResult _onBack() {
    // Home stays mounted under pushed pages (library, detail, settings…). Its back listener
    // must only act while home itself is on top; otherwise let the router pop normally.
    final shellRoute = ModalRoute.of(Navigator.of(context).context);
    if (ModalRoute.of(context)?.isCurrent != true || shellRoute?.isCurrent == false || context.canPop()) return KeyEventResult.ignored;
    if (_tab != HomeTab.media) {
      setState(() => _tab = HomeTab.media);
      _tabNodes[HomeTab.media]!.requestFocus();
      return KeyEventResult.handled;
    }
    if (app.settings.b('home.backToTop') && _scroll.hasClients && _scroll.offset > 10) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      _tabNodes[HomeTab.media]!.requestFocus();
      return KeyEventResult.handled;
    }
    unawaited(_confirmExit());
    return KeyEventResult.handled;
  }

  Future<void> _confirmExit() async {
    final r = await showTvDialog<String>(
      context,
      title: '退出柴柴TV？',
      content: const Text('也可以回到服务器列表，切换到其他服务器。'),
      actions: (c) => [
        TvButton(label: '退出软件', danger: true, onPressed: () => Navigator.of(c).pop('exit')),
        TvButton(label: '切换服务器', onPressed: () => Navigator.of(c).pop('servers')),
        TvButton(label: '取消', autofocus: true, onPressed: () => Navigator.of(c).pop()),
      ],
    );
    if (!mounted) return;
    if (r == 'exit') unawaited(SystemNavigator.pop());
    if (r == 'servers') context.go('/servers');
  }

  /// Menu key on home: backup-route switch and per-server library visibility.
  Future<void> _mediaMenu() async {
    final c = client;
    if (c == null) return;
    final s = c.server;
    final r = await pickTv<String>(
      context,
      title: '媒体菜单',
      options: [if (s.backupRoutes.isNotEmpty) ('route', '切换备选线路', s.activeRoute?.alias ?? '主线路'), ('hide', '隐藏媒体库', '${_hidden.length} 个已隐藏'), ('refresh', '刷新首页', null)],
    );
    if (!mounted) return;
    switch (r) {
      case 'route':
        final id = await pickTv<String>(
          context,
          title: '切换备选线路',
          selected: s.activeBackupRouteId ?? '',
          options: [('', '主线路', s.primaryEndpoint.display), for (final b in s.backupRoutes) (b.id, b.alias, b.endpoint.display)],
        );
        if (id == null) return;
        await app.switchRoute(s, id.isEmpty ? null : id);
        app.toast('线路已切换到 ${id.isEmpty ? '主线路' : s.backupRoutes.firstWhere((b) => b.id == id).alias}');
        await _load(force: true);
      case 'hide':
        final views = _allViews;
        if (views.isEmpty) return;
        while (mounted) {
          if (!mounted) return;
          final v = await pickTv<String>(context, title: '隐藏媒体库（确认键切换）', options: [for (final x in views) (x.id, x.name, _hidden.contains(x.id) ? '已隐藏' : '显示中'), ('@done', '完成', null)]);
          if (v == null || v == '@done') break;
          final h = {..._hidden};
          h.contains(v) ? h.remove(v) : h.add(v);
          await app.settings.setBlob('home.hidden.${s.id}', h.toList());
        }
        if (mounted) setState(() {});
      case 'refresh':
        await _load(force: true);
    }
  }

  Set<String> get _hidden => {...?(app.settings.blob<List>('home.hidden.${client?.server.id}'))?.map((e) => '$e')};
  List<MediaItem> get _allViews => _data?.views ?? const [];

  void _onFocusItem(MediaItem i) {
    _focusDebounce?.cancel();
    _focusDebounce = Timer(const Duration(milliseconds: 280), () {
      if (mounted) _focused.value = i;
    });
  }

  void _selectTab(HomeTab t) {
    if (_tab == t) return;
    setState(() => _tab = t);
  }

  @override
  Widget build(BuildContext context) {
    final c = client;
    if (c == null) return const SizedBox.shrink();
    final p = context.pal;
    final showBackdrop = app.settings.b('home.backdrop') && _tab == HomeTab.media;
    return BackButtonListener(
      onBackButtonPressed: () async => _onBack() == KeyEventResult.handled,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (n, e) {
          if (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.contextMenu || e.logicalKey == LogicalKeyboardKey.keyM) && _tab == HomeTab.media) {
            unawaited(_mediaMenu());
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Stack(
          children: [
            if (showBackdrop)
              Positioned.fill(
                child: RepaintBoundary(
                  child: ValueListenableBuilder<MediaItem?>(
                    valueListenable: _focused,
                    builder: (context, focused, _) {
                      final bd = c.backdrop(focused ?? _data?.hero ?? MediaItem(const {}), width: 1280);
                      if (bd == null) return const SizedBox.shrink();
                      return AnimatedSwitcher(
                        duration: const Duration(milliseconds: 400),
                        child: Stack(
                          key: ValueKey(bd),
                          fit: StackFit.expand,
                          children: [
                            NetImage(bd, headers: c.mediaHeaders, alignment: Alignment.topRight),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [p.bg, p.bg.withValues(alpha: .82), p.bg.withValues(alpha: .35)],
                                  stops: const [0, .45, 1],
                                ),
                              ),
                            ),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [p.bg, p.bg.withValues(alpha: 0)], stops: const [0, .6]),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TopBar(
                  app: app,
                  tab: _tab,
                  nodes: _tabNodes,
                  serverTitle: c.server.title,
                  updateDot: widget.svc.update.available.value != null,
                  onServer: _switchServer,
                  onTab: _selectTab,
                  onSettings: () => context.push('/settings'),
                ),
                Expanded(child: _body(c)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(EmbyClient c) {
    switch (_tab) {
      case HomeTab.media:
        if (_loading && _data == null) return const StateView(loading: true);
        if (_error != null && _data == null) return StateView(error: _error, onRetry: () => _load(force: true));
        final d = _data!;
        if (d.isEmpty) return const StateView(empty: '这个服务器暂无可显示的媒体库。');
        return _MediaRows(data: d.withoutViews(_hidden), client: c, app: app, scroll: _scroll, onOpen: _openItem, onPlay: _play, onMenu: _itemMenu, onFocusItem: _onFocusItem);
      case HomeTab.favorites:
        return _GridTab(key: const ValueKey('fav'), client: c, load: () => c.favorites(limit: 200), empty: '这个服务器暂无剧集或电影收藏。', onOpen: _openItem, onMenu: _itemMenu);
      case HomeTab.history:
        return _GridTab(
          key: const ValueKey('hist'),
          client: c,
          load: () async => (await c.items(sort: LibrarySort.played, filters: 'IsPlayed', includeTypes: 'Movie,Episode', limit: 200)).items,
          empty: '这个服务器暂无历史记录。',
          onOpen: _openItem,
          onMenu: _itemMenu,
          landscape: true,
        );
      case HomeTab.search:
        return SearchView(app: app, svc: widget.svc, initialQuery: widget.initialQuery, onOpen: _openItem);
    }
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.app, required this.tab, required this.nodes, required this.serverTitle, required this.updateDot, required this.onServer, required this.onTab, required this.onSettings});
  final AppState app;
  final HomeTab tab;
  final Map<HomeTab, FocusNode> nodes;
  final String serverTitle;
  final bool updateDot;
  final VoidCallback onServer, onSettings;
  final ValueChanged<HomeTab> onTab;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final transparent = app.settings.b('home.transparentTabs');
    final confirm = app.settings.b('home.tabNeedsConfirm');
    Widget btn(String label, IconData icon, {required bool selected, required VoidCallback onPressed, FocusNode? node, bool autofocus = false, bool dot = false, ValueChanged<bool>? onFocus}) =>
        PadRight(
          10,
          child: TvFocusable(
            focusNode: node,
            autofocus: autofocus,
            radius: 999,
            scale: 1.06,
            ensureVisible: false,
            onPressed: onPressed,
            onFocus: onFocus,
            semanticLabel: label,
            builder: (c, f) {
              final bg = f ? p.accent : (selected ? p.surfaceRaised : (transparent ? null : p.surface.withValues(alpha: .7)));
              final fg = f ? p.onAccent : p.text;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(999),
                  border: selected && !f ? Border.all(color: p.accent, width: 1.5) : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: fg),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width - 690).clamp(74, 180)),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.type.bodyStrong?.copyWith(color: fg, fontSize: 15),
                      ),
                    ),
                    if (dot)
                      Container(
                        margin: const EdgeInsets.only(left: 6),
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(color: Palette.warning, shape: BoxShape.circle),
                      ),
                  ],
                ),
              );
            },
          ),
        );
    Widget tabBtn(HomeTab t, String label, IconData icon) => btn(
      label,
      icon,
      selected: tab == t,
      node: nodes[t],
      autofocus: t == tab,
      onPressed: () => onTab(t),
      onFocus: confirm
          ? null
          : (f) {
              if (f) onTab(t);
            },
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, 6),
      child: FocusTraversalGroup(
        child: Row(
          children: [
            btn(serverTitle, FluentIcons.server, selected: false, onPressed: onServer),
            tabBtn(HomeTab.media, '媒体', FluentIcons.video),
            tabBtn(HomeTab.favorites, '收藏', FluentIcons.heart),
            tabBtn(HomeTab.history, '历史', FluentIcons.history),
            tabBtn(HomeTab.search, '搜索', FluentIcons.search),
            btn('设置', FluentIcons.settings, selected: false, onPressed: onSettings, dot: updateDot),
          ],
        ),
      ),
    );
  }
}

class _MediaRows extends StatelessWidget {
  const _MediaRows({required this.data, required this.client, required this.app, required this.scroll, required this.onOpen, required this.onPlay, required this.onMenu, required this.onFocusItem});
  final HomeData data;
  final EmbyClient client;
  final AppState app;
  final ScrollController scroll;
  final ValueChanged<MediaItem> onOpen, onPlay, onMenu, onFocusItem;

  @override
  Widget build(BuildContext context) {
    final more = app.settings.b('home.moreButton');
    final titleClickable = app.settings.b('home.titleClickable');
    final rows = <Widget>[];
    void addRow(String title, List<MediaItem> items, {CardShape? shape, VoidCallback? onMore, bool resume = false}) {
      if (items.isEmpty) return;
      final s = shape ?? shapeFor(items.first);
      rows.add(
        titleClickable && onMore != null
            ? Padding(
                padding: const EdgeInsets.fromLTRB(Tv.safeH - 4, Tv.gap, Tv.safeH, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TvButton(label: '$title  ›', compact: true, onPressed: onMore),
                ),
              )
            : RowHeader(title),
      );
      final extra = more && onMore != null ? 1 : 0;
      rows.add(
        TvRow(
          height: rowHeight(context, s),
          itemCount: items.length + extra,
          itemBuilder: (c, i) {
            if (extra == 1 && i == 0) return MoreTile(shape: s, onPressed: onMore!);
            final it = items[i - extra];
            return MediaCard(
              item: it,
              client: client,
              shape: s,
              onPressed: () => resume ? onPlay(it) : onOpen(it),
              onLongPress: () => onMenu(it),
              onFocus: (f) {
                if (f) onFocusItem(it);
              },
            );
          },
        ),
      );
    }

    if (data.resume.isNotEmpty) addRow('继续观看', data.resume, shape: CardShape.landscape, resume: true);
    if (data.views.isNotEmpty) addRow('我的媒体', data.views, shape: CardShape.landscape);
    if (data.favorites.isNotEmpty) addRow('收藏', data.favorites);
    for (final v in data.views) {
      final l = data.latest[v.id];
      if (l == null || l.isEmpty) continue;
      addRow('最新${v.name}', l, onMore: () => onOpen(v));
    }
    return FocusTraversalGroup(
      child: ListView(controller: scroll, padding: const EdgeInsets.only(bottom: 60), children: rows),
    );
  }
}

class _GridTab extends StatefulWidget {
  const _GridTab({required this.client, required this.load, required this.empty, required this.onOpen, required this.onMenu, this.landscape = false, super.key});
  final EmbyClient client;
  final Future<List<MediaItem>> Function() load;
  final String empty;
  final ValueChanged<MediaItem> onOpen, onMenu;
  final bool landscape;
  @override
  State<_GridTab> createState() => _GridTabState();
}

class _GridTabState extends State<_GridTab> {
  List<MediaItem>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      final l = await widget.load();
      if (mounted) {
        setState(() {
          _items = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return StateView(error: _error, onRetry: _run);
    if (_items == null) return const StateView(loading: true);
    if (_items!.isEmpty) return StateView(empty: widget.empty);
    final shape = widget.landscape ? CardShape.landscape : CardShape.poster;
    final size = cardSize(context, shape);
    return GridView.builder(
      clipBehavior: Clip.none,
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.gap, Tv.safeH, 60),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: size.width + 14, mainAxisExtent: size.height + 64, crossAxisSpacing: 14, mainAxisSpacing: 14),
      itemCount: _items!.length,
      itemBuilder: (c, i) =>
          MediaCard(item: _items![i], client: widget.client, shape: shape, autofocus: false, onPressed: () => widget.onOpen(_items![i]), onLongPress: () => widget.onMenu(_items![i])),
    );
  }
}
