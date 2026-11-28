import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import '../../data/emby/server_config.dart';
import '../aggregate/aggregate_search.dart';
import '../common/media_card.dart';
import '../player/playback.dart';

/// Movie / series detail: backdrop + logo, meta, overview, actions, versions,
/// seasons & episodes, cast, similar, collections, other-server versions.
class DetailPage extends StatefulWidget {
  const DetailPage({required this.app, required this.svc, required this.itemId, this.episodeId, this.serverId, this.preselectSourceId, super.key});
  final AppState app;
  final Services svc;
  final String itemId;
  final String? episodeId, serverId, preselectSourceId;
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> with RouteAware {
  ModalRoute<dynamic>? _shell;
  FocusNode? _playLauncher;
  bool _awaitingPlayer = false;
  MediaItem? _item;
  String? _error;
  List<MediaItem> _seasons = [], _episodes = [], _similar = [], _collections = [];
  MediaItem? _season, _nextUp;
  MediaSource? _source;
  List<AggregateHit> _otherServers = [];
  bool _otherLoading = false;
  late EmbyClient _client;
  late ServerConfig _server;
  bool _ownClient = false;
  int _seasonRequest = 0;

  late final AppState app = widget.app;

  @override
  void initState() {
    super.initState();
    final s = widget.serverId == null ? app.servers.active : app.servers.byId(widget.serverId!);
    if (s == null) {
      _error = '找不到服务器，请返回服务器列表';
      return;
    }
    _server = s;
    _client = app.clientFor(_server);
    _ownClient = true;
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(Navigator.of(context).context);
    if (route == _shell) return;
    widget.svc.rootRoutes.unsubscribe(this);
    _shell = route;
    if (route != null) widget.svc.rootRoutes.subscribe(this, route);
  }

  @override
  void didPopNext() {
    if (!_awaitingPlayer) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_awaitingPlayer || _shell?.isCurrent != true || ModalRoute.of(context)?.isCurrent != true) return;
      _awaitingPlayer = false;
      final launcher = _playLauncher;
      _playLauncher = null;
      if (launcher?.context != null && launcher!.canRequestFocus) launcher.requestFocus();
      _nextUp = null;
      unawaited(_load());
    });
  }

  @override
  void dispose() {
    widget.svc.rootRoutes.unsubscribe(this);
    if (_ownClient) _client.close();
    super.dispose();
  }

  String get _group => _item?.seriesId ?? _item?.id ?? widget.itemId;

  Future<void> _load() async {
    try {
      final item = await _client.item(widget.itemId);
      if (!mounted) return;
      setState(() {
        _item = item;
        _error = null;
        if (item.mediaSources.isNotEmpty) {
          _source = pickVersion(item.mediaSources, app.settings, app.memory, _server.id, item.id, preferId: widget.preselectSourceId);
        }
      });
      unawaited(_client.similar(item.id).then((v) => mounted ? setState(() => _similar = v) : null).catchError((_) {}));
      unawaited(_client.containingCollections(item.id).then((v) => mounted ? setState(() => _collections = v) : null).catchError((_) {}));
      if (item.isSeries) await _loadSeries(item);
      if (mounted && app.settings.b('detail.aggregateVersions') && app.servers.servers.where((s) => s.isLoggedIn).length > 1) unawaited(_loadOtherServers(item));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _loadSeries(MediaItem series) async {
    final seasons = await _client.seasons(series.id);
    MediaItem? target;
    if (widget.episodeId != null) {
      try {
        final ep = await _client.item(widget.episodeId!);
        target = seasons.where((s) => s.id == ep.seasonId).firstOrNull;
        _nextUp = ep;
      } catch (_) {}
    }
    _nextUp ??= await _client.nextUp(series.id).catchError((_) => null);
    target ??= seasons.where((s) => s.id == _nextUp?.seasonId).firstOrNull ?? seasons.firstOrNull;
    if (!mounted) return;
    setState(() {
      _seasons = seasons;
      _season = target;
    });
    if (target != null) await _loadEpisodes(target);
  }

  Future<void> _loadEpisodes(MediaItem season) async {
    final request = ++_seasonRequest;
    try {
      final eps = await _client.episodes(_item!.id, seasonId: season.id);
      if (!mounted || request != _seasonRequest) return;
      setState(() {
        _season = season;
        _episodes = eps;
      });
    } catch (e) {
      if (mounted && request == _seasonRequest) app.toast('分集加载失败：$e', error: true);
    }
  }

  Future<void> _loadOtherServers(MediaItem item) async {
    setState(() => _otherLoading = true);
    try {
      final hits = await AggregateSearch(app).sameTitle(item, excludeServerId: _server.id);
      if (mounted) setState(() => _otherServers = hits);
    } finally {
      if (mounted) setState(() => _otherLoading = false);
    }
  }

  void _play(MediaItem target, {bool fromStart = false, String? sourceId}) {
    _playLauncher = FocusManager.instance.primaryFocus;
    _awaitingPlayer = true;
    final start = fromStart ? 0 : (target.userData?.playbackPositionTicks ?? 0);
    final src = sourceId ?? (target.id == _item?.id ? _source?.id : null);
    context.push('/player/${target.id}?server=${_server.id}&start=$start${src != null ? '&source=$src' : ''}&t=${DateTime.now().millisecondsSinceEpoch}');
  }

  Future<void> _toggleFav() async {
    final i = _item!;
    try {
      await _client.setFavorite(i.id, !(i.userData?.isFavorite ?? false));
      await _load();
    } catch (e) {
      app.toast('$e', error: true);
    }
  }

  Future<void> _togglePlayed([MediaItem? x]) async {
    final i = x ?? _item!;
    try {
      await _client.setPlayed(i.id, !(i.userData?.played ?? false));
      if (x != null && _season != null) {
        await _loadEpisodes(_season!);
      } else {
        await _load();
      }
    } catch (e) {
      app.toast('$e', error: true);
    }
  }

  Future<void> _pickVersion() async {
    final i = _item!;
    final list = sortVersions(i.mediaSources, app.settings);
    final r = await pickTv<String>(context, title: '选择版本', selected: _source?.id, options: [for (final m in list) (m.id, m.name ?? versionLabel(m), mediaInfoTags(m).join(' · '))]);
    if (r == null || !mounted) return;
    final m = i.mediaSources.firstWhere((x) => x.id == r);
    setState(() => _source = m);
    if (app.settings.b('prio.rememberVersion')) await app.memory.setVersion(_server.id, _group, versionDescriptor(m));
  }

  Future<void> _episodeMenu(MediaItem e) async {
    final r = await pickTv<String>(
      context,
      title: '${e.episodeLabel} ${e.name}',
      options: [
        ('play', (e.userData?.playbackPositionTicks ?? 0) > 0 ? '继续播放' : '播放', null),
        if ((e.userData?.playbackPositionTicks ?? 0) > 0) ('restart', '从头播放', null),
        ('played', e.userData?.played == true ? '标记为未观看' : '标记为已观看', null),
        if ((e.overview ?? '').isNotEmpty) ('info', '剧情简介', null),
      ],
    );
    if (!mounted) return;
    switch (r) {
      case 'play':
        _play(e);
      case 'restart':
        _play(e, fromStart: true);
      case 'played':
        await _togglePlayed(e);
      case 'info':
        await showTvDialog(
          context,
          title: e.name,
          content: Text(e.overview ?? ''),
          actions: (c) => [TvButton(label: '关闭', autofocus: true, onPressed: () => Navigator.of(c).pop())],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    if (_error != null) return StateView(error: _error, onRetry: _ownClient ? _load : null);
    final i = _item;
    if (i == null) return const StateView(loading: true);
    final bd = _client.backdrop(i, width: 1600);
    final logo = _client.logo(i);
    final resumeTicks = i.isSeries ? (_nextUp?.userData?.playbackPositionTicks ?? 0) : (i.userData?.playbackPositionTicks ?? 0);
    final playTarget = i.isSeries ? _nextUp : i;
    final meta = <String>[
      if (i.productionYear != null) '${i.productionYear}',
      if (i.officialRating != null) i.officialRating!,
      if (i.runTimeTicks != null && !i.isSeries) formatRuntime(i.runtime),
      if (i.isSeries && i.childCount != null) '${i.childCount} 季',
      ...i.genres.take(3),
    ];
    final focusOverview = app.settings.b('detail.focusableOverview');
    return Stack(
      children: [
        if (bd != null)
          Positioned.fill(
            child: NetImage(bd, headers: _client.mediaHeaders, alignment: Alignment.topRight),
          ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [p.bg, p.bg.withValues(alpha: .88), p.bg.withValues(alpha: .25)], stops: const [0, .5, 1]),
            ),
          ),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [p.bg, p.bg.withValues(alpha: 0)], stops: const [.05, .55]),
            ),
          ),
        ),
        FocusTraversalGroup(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(0, Tv.safeV, 0, 60),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Tv.safeH),
                child: SizedBox(
                  width: 560,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (logo != null)
                        SizedBox(
                          height: 90,
                          width: 360,
                          child: NetImage(
                            logo,
                            headers: _client.mediaHeaders,
                            fit: BoxFit.contain,
                            alignment: Alignment.centerLeft,
                            placeholder: Text(i.name, style: context.type.display),
                          ),
                        )
                      else
                        Text(i.name, style: context.type.display, maxLines: 2, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (i.communityRating != null) Text('★ ${i.communityRating!.toStringAsFixed(1)}', style: context.type.bodyStrong?.copyWith(color: Palette.warning)),
                          if (i.providerIds['Imdb'] != null) Text('IMDb', style: context.type.caption),
                          for (final m in meta) Text(m, style: context.type.body),
                          if (_server.id != app.servers.activeId) Text('来自 ${_server.title}', style: context.type.caption?.copyWith(color: p.accent)),
                        ],
                      ),
                      if (_source != null) PadTop(8, child: Wrap(spacing: 8, runSpacing: 6, children: [for (final t in mediaInfoTags(_source!)) _Chip(t)])),
                      const SizedBox(height: 12),
                      if ((i.overview ?? '').isNotEmpty)
                        focusOverview
                            ? TvFocusable(
                                scale: 1.0,
                                onPressed: () => showTvDialog(
                                  context,
                                  title: '剧情简介',
                                  content: Text(i.overview!),
                                  actions: (c) => [TvButton(label: '关闭', autofocus: true, onPressed: () => Navigator.of(c).pop())],
                                ),
                                builder: (c, f) => Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Text(i.overview!, maxLines: 4, overflow: TextOverflow.ellipsis, style: context.type.body),
                                ),
                              )
                            : Text(i.overview!, maxLines: 4, overflow: TextOverflow.ellipsis, style: context.type.body)
                      else
                        Text('暂无简介', style: context.type.caption),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          if (playTarget != null)
                            TvButton(
                              label: resumeTicks > 0
                                  ? '继续 ${formatDuration(ticksToDuration(resumeTicks))}${i.isSeries ? ' ${playTarget.episodeLabel}' : ''}'
                                  : (i.isSeries ? '播放 ${playTarget.episodeLabel}' : '播放'),
                              icon: FluentIcons.play,
                              primary: true,
                              autofocus: true,
                              onPressed: () => _play(playTarget),
                            ),
                          if (resumeTicks > 0 && playTarget != null) TvButton(label: '从头播放', icon: FluentIcons.reset, onPressed: () => _play(playTarget, fromStart: true)),
                          if (i.mediaSources.length > 1) TvButton(label: '版本 ${i.mediaSources.length}', icon: FluentIcons.stack, onPressed: _pickVersion),
                          TvButton(
                            autofocus: playTarget == null,
                            label: i.userData?.isFavorite == true ? '已收藏' : '收藏',
                            icon: i.userData?.isFavorite == true ? FluentIcons.heart_fill : FluentIcons.heart,
                            onPressed: _toggleFav,
                          ),
                          TvButton(label: i.userData?.played == true ? '已观看' : '标记已看', icon: FluentIcons.check_mark, onPressed: () => _togglePlayed()),
                          if (app.servers.servers.where((s) => s.isLoggedIn).length > 1)
                            TvButton(label: '其他服资源', icon: FluentIcons.search_and_apps, onPressed: () => context.push('/aggregate?q=${Uri.encodeComponent(i.name)}')),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_otherServers.isNotEmpty || _otherLoading) ...[
                const RowHeader('多服版本'),
                if (_otherLoading && _otherServers.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: Tv.safeH),
                    child: ProgressBar(),
                  )
                else
                  SizedBox(
                    height: 82,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      clipBehavior: Clip.none,
                      padding: const EdgeInsets.symmetric(horizontal: Tv.safeH, vertical: 8),
                      itemCount: _otherServers.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (c, k) {
                        final h = _otherServers[k];
                        return TvFocusable(
                          onPressed: () => context.push('/detail/${h.item.id}?server=${h.server.id}'),
                          builder: (c, f) => Container(
                            width: 250,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(color: f ? p.surfaceRaised : p.surface, borderRadius: BorderRadius.circular(Tv.radius)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(h.server.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.bodyStrong),
                                Text(h.tags.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
              if (i.isSeries && _seasons.isNotEmpty) ...[
                const SizedBox(height: Tv.gap),
                SizedBox(
                  height: 56,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: Tv.safeH, vertical: 6),
                    itemCount: _seasons.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (c, k) => TvButton(label: _seasons[k].name, primary: _seasons[k].id == _season?.id, compact: true, onPressed: () => _loadEpisodes(_seasons[k])),
                  ),
                ),
                if (_episodes.isNotEmpty)
                  TvRow(
                    height: rowHeight(context, CardShape.landscape) + 20,
                    itemCount: _episodes.length,
                    itemBuilder: (c, k) {
                      final e = _episodes[k];
                      return MediaCard(item: e, client: _client, shape: CardShape.landscape, autofocus: false, onPressed: () => _play(e), onLongPress: () => _episodeMenu(e));
                    },
                  ),
              ],
              if (i.people.isNotEmpty) ...[
                const RowHeader('演职人员'),
                SizedBox(
                  height: 170,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    padding: const EdgeInsets.symmetric(horizontal: Tv.safeH, vertical: 8),
                    itemCount: i.people.length.clamp(0, 40),
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (c, k) {
                      final pe = i.people[k];
                      return SizedBox(
                        width: 96,
                        child: Column(
                          children: [
                            TvFocusable(
                              radius: 48,
                              onPressed: () => context.push('/person/${pe.id}?name=${Uri.encodeComponent(pe.name)}&tag=${pe.primaryImageTag ?? ''}&server=${_server.id}'),
                              builder: (c, f) => ClipOval(
                                child: SizedBox(
                                  width: 96,
                                  height: 96,
                                  child: NetImage(
                                    pe.primaryImageTag == null ? null : _client.imageUrl(pe.id, 'Primary', tag: pe.primaryImageTag, maxWidth: 200),
                                    headers: _client.mediaHeaders,
                                    placeholder: Container(color: p.surfaceRaised, alignment: Alignment.center, child: Text(pe.name.characters.firstOrNull ?? '?')),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              pe.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.type.caption?.copyWith(color: p.text),
                            ),
                            if (pe.role != null) Text(pe.role!, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption?.copyWith(fontSize: 14)),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
              if (_collections.isNotEmpty) ...[
                const RowHeader('所属合集'),
                TvRow(
                  height: rowHeight(context, CardShape.poster),
                  itemCount: _collections.length,
                  itemBuilder: (c, k) => MediaCard(
                    item: _collections[k],
                    client: _client,
                    shape: CardShape.poster,
                    onPressed: () => context.push('/collection/${_collections[k].id}?title=${Uri.encodeComponent(_collections[k].name)}&server=${_server.id}'),
                  ),
                ),
              ],
              if (_similar.isNotEmpty) ...[
                const RowHeader('类似作品'),
                TvRow(
                  height: rowHeight(context, CardShape.poster),
                  itemCount: _similar.length,
                  itemBuilder: (c, k) => MediaCard(item: _similar[k], client: _client, shape: CardShape.poster, onPressed: () => context.push('/detail/${_similar[k].id}?server=${_server.id}')),
                ),
              ],
              if (_source != null) ...[
                const RowHeader('媒体信息'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Tv.safeH),
                  child: _MediaInfo(source: _source!),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.t);
  final String t;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: context.pal.surface.withValues(alpha: .75),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: context.pal.stroke),
    ),
    child: Text(t, style: context.type.caption?.copyWith(color: context.pal.text, fontSize: 14)),
  );
}

class _MediaInfo extends StatelessWidget {
  const _MediaInfo({required this.source});
  final MediaSource source;
  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[
      ('文件', (source.path ?? source.name ?? '').split(RegExp(r'[\\/]')).last),
      ('大小', formatBytes(source.size)),
      ('码率', formatBitrate(source.bitrate)),
      for (final s in source.mediaStreams)
        (
          switch (s.type) {
            'Video' => '视频',
            'Audio' => '音频',
            'Subtitle' => '字幕',
            _ => s.type,
          },
          [
            s.label,
            if (s.isVideo) ...[
              if (s.width != null) '${s.width}×${s.height}',
              if (s.averageFrameRate != null) '${s.averageFrameRate!.toStringAsFixed(3)} fps',
              if (s.bitRate != null) formatBitrate(s.bitRate),
              if (s.pixelFormat != null) s.pixelFormat!,
              if (s.colorPrimaries != null) s.colorPrimaries!,
            ],
            if (s.isAudio) ...[if (s.channelLayout != null) s.channelLayout!, if (s.sampleRate != null) '${s.sampleRate} Hz', if (s.bitRate != null) formatBitrate(s.bitRate)],
            if (s.isSubtitle) ...[if (s.isExternal) '外挂', if (s.isForced) '强制', if (s.isDefault) '默认'],
          ].where((x) => x.isNotEmpty).join(' · '),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 60, child: Text(r.$1, style: context.type.caption)),
                Expanded(
                  child: Text(
                    r.$2,
                    style: context.type.caption?.copyWith(color: context.pal.text),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
