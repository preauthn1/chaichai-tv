import 'dart:async';
import 'dart:convert';

import 'package:android_tv_text_field/native_textfield_tv.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import '../aggregate/aggregate_search.dart';
import '../common/media_card.dart';

/// iQiyi suggestion endpoint used by the reference app for "云端联想".
Future<List<String>> iqiyiSuggest(AppState app, String key) async {
  if (key.trim().isEmpty) return const [];
  final dio = buildDio(trustAll: false, proxy: app.proxyFor(media: false), receive: const Duration(seconds: 6));
  try {
    final r = await dio.get('https://suggest.video.iqiyi.com/?if=mobile&key=${Uri.encodeQueryComponent(key)}', options: Options(responseType: ResponseType.plain));
    final d = jsonDecode('${r.data}') as Map;
    final list = (d['data'] as List?) ?? const [];
    return {
      for (final e in list.whereType<Map>())
        if ('${e['name'] ?? ''}'.isNotEmpty) '${e['name']}',
    }.take(10).toList();
  } catch (_) {
    return const [];
  } finally {
    dio.close(force: true);
  }
}

/// Search tab: remote-friendly input (TV field or phone), cloud suggestions,
/// history, results grid; optional aggregate mode across all servers.
class SearchView extends StatefulWidget {
  const SearchView({required this.app, required this.svc, required this.onOpen, this.aggregate, this.initialQuery, super.key});
  final AppState app;
  final Services svc;
  final ValueChanged<MediaItem> onOpen;
  final bool? aggregate;
  final String? initialQuery;
  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final _ctrl = NativeTextFieldController();
  final _deb = SearchDebounce();
  List<String> _suggest = [];
  List<MediaItem>? _results;
  List<AggregateHit>? _hits;
  bool _busy = false;
  String _last = '';
  int _queryGeneration = 0;

  AppState get app => widget.app;
  bool get _agg => widget.aggregate ?? app.settings.b('aggregate.inSearch');

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onChanged);
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _ctrl.text = widget.initialQuery!;
      unawaited(_search(widget.initialQuery!));
    }
  }

  @override
  void dispose() {
    _deb.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    final q = _ctrl.text.trim();
    if (q == _last) return;
    _last = q;
    if (!app.settings.b('search.cloudSuggest')) return;
    _deb.run(const Duration(milliseconds: 350), () async {
      final s = await iqiyiSuggest(app, q);
      if (mounted && _ctrl.text.trim() == q) setState(() => _suggest = s);
    });
  }

  Future<void> _search(String q) async {
    q = q.trim();
    if (q.isEmpty) return;
    final generation = ++_queryGeneration;
    await app.memory.addSearch(q);
    if (!mounted || generation != _queryGeneration) return;
    setState(() {
      _busy = true;
      _results = null;
      _hits = null;
    });
    try {
      if (_agg) {
        final hits = await AggregateSearch(app).search(q);
        if (mounted && generation == _queryGeneration) setState(() => _hits = AggregateSearch.sort(hits, app.settings.s('aggregate.sort'), [for (final s in app.servers.servers) s.id]));
      } else {
        final r = await app.client!.search(q);
        if (mounted && generation == _queryGeneration) setState(() => _results = r);
      }
    } catch (e) {
      if (!mounted || generation != _queryGeneration) return;
      app.toast('搜索失败：$e', error: true);
    } finally {
      if (mounted && generation == _queryGeneration) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = app.memory.searchHistory();
    final native = app.settings.s('input.mode') == 'native';
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.gap, Tv.safeH, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 300,
            child: FocusTraversalGroup(
              child: ListView(
                children: [
                  TvField(label: _agg ? '聚合搜索' : '搜索', controller: _ctrl, nativeInput: native, placeholder: '输入影片名称', onSubmitted: _search),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TvButton(label: '搜索', autofocus: widget.aggregate == true, icon: FluentIcons.search, primary: true, onPressed: () => _search(_ctrl.text)),
                      ),
                      const SizedBox(width: 8),
                      TvButton(
                        label: '扫码输入',
                        icon: FluentIcons.q_r_code,
                        onPressed: () async {
                          final q = await context.push<String>('/phone?purpose=search');
                          if (q != null && mounted) {
                            _ctrl.text = q;
                            await _search(q);
                          }
                        },
                      ),
                    ],
                  ),
                  if (_suggest.isNotEmpty) ...[
                    PadTop(16, child: Text('云端联想', style: context.type.bodyStrong)),
                    for (final s in _suggest)
                      PadTop(
                        6,
                        child: TvButton(
                          label: s,
                          compact: true,
                          onPressed: () {
                            _ctrl.text = s;
                            _search(s);
                          },
                        ),
                      ),
                  ] else if (history.isNotEmpty) ...[
                    PadTop(
                      16,
                      child: Row(
                        children: [
                          Expanded(child: Text('搜索历史', style: context.type.bodyStrong)),
                          TvButton(
                            label: '清空',
                            compact: true,
                            onPressed: () async {
                              await app.memory.clearSearch();
                              if (!mounted) return;
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                    for (final s in history.take(12))
                      PadTop(
                        6,
                        child: TvButton(
                          label: s,
                          compact: true,
                          onPressed: () {
                            _ctrl.text = s;
                            _search(s);
                          },
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: Tv.gapLarge),
          Expanded(child: _resultsView()),
        ],
      ),
    );
  }

  Widget _resultsView() {
    if (_busy) return const StateView(loading: true);
    if (_agg && _hits != null) return AggregateResults(app: app, hits: _hits!);
    final r = _results;
    if (r == null) return StateView(empty: _agg ? '在所有服务器中搜索电影和剧集' : '输入关键词搜索电影、剧集、合集和演员');
    if (r.isEmpty) return const StateView(empty: '没有找到结果');
    final c = app.client!;
    final size = cardSize(context, CardShape.poster);
    return GridView.builder(
      clipBehavior: Clip.none,
      padding: const EdgeInsets.only(bottom: 60, top: 8),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: size.width + 14, mainAxisExtent: size.height + 64, crossAxisSpacing: 14, mainAxisSpacing: 14),
      itemCount: r.length,
      itemBuilder: (ctx, i) => MediaCard(item: r[i], client: c, shape: CardShape.poster, onPressed: () => widget.onOpen(r[i])),
    );
  }
}

/// Result grid for aggregate search: one card per work, badge = server count.
class AggregateResults extends StatelessWidget {
  const AggregateResults({required this.app, required this.hits, super.key});
  final AppState app;
  final List<AggregateHit> hits;

  @override
  Widget build(BuildContext context) {
    if (hits.isEmpty) return const StateView(empty: '所有服务器都没有找到结果');
    final groups = groupByWork(hits).values.toList();
    final size = cardSize(context, CardShape.poster);
    final tags = app.settings.b('aggregate.versionTags');
    return GridView.builder(
      clipBehavior: Clip.none,
      padding: const EdgeInsets.only(bottom: 60, top: 8),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: size.width + 14, mainAxisExtent: size.height + 64, crossAxisSpacing: 14, mainAxisSpacing: 14),
      itemCount: groups.length,
      itemBuilder: (ctx, i) {
        final g = groups[i];
        final first = g.first;
        final client = app.clientFor(first.server);
        return MediaCard(
          item: first.item,
          client: client,
          shape: CardShape.poster,
          badge: g.length > 1 ? '${g.length} 服' : (tags ? (first.tags.firstOrNull ?? first.server.title) : first.server.title),
          onPressed: () async {
            if (g.length == 1) {
              context.push('/detail/${first.item.id}?server=${first.server.id}');
              return;
            }
            final pick = await pickTv<int>(context, title: first.item.name, options: [for (var k = 0; k < g.length; k++) (k, g[k].server.title, g[k].tags.join(' · '))]);
            if (pick != null && context.mounted) context.push('/detail/${g[pick].item.id}?server=${g[pick].server.id}');
          },
        );
      },
    );
  }
}
