import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_state.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import '../common/media_card.dart';

/// Paged library / collection grid with sort and filters.
class LibraryPage extends StatefulWidget {
  const LibraryPage({required this.app, required this.libraryId, required this.title, required this.collection, this.serverId, super.key});
  final AppState app;
  final String libraryId, title;
  final bool collection;
  final String? serverId;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _items = <MediaItem>[];
  int _total = -1;
  bool _loading = false;
  bool _prefetchQueued = false;
  String? _error;
  late LibrarySort _sort;
  String? _filter; // IsUnplayed / IsPlayed / IsFavorite
  int _gen = 0;

  AppState get app => widget.app;
  String get _sortKey => app.settings.b('library.perLibrarySort') ? 'lib.sort.${widget.libraryId}' : 'lib.sort.all';

  EmbyClient? _owned;
  EmbyClient? get _client => widget.serverId == null ? app.client : _owned;

  @override
  void dispose() {
    _owned?.close();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final server = widget.serverId == null ? null : app.servers.byId(widget.serverId!);
    if (server != null) _owned = app.clientFor(server);
    _sort = LibrarySort.byName(app.settings.prefs.getString(_sortKey) ?? app.settings.s('library.defaultSort'));
    if (widget.collection) _sort = LibrarySort.premiere;
    unawaited(_more());
  }

  Future<void> _reset() async {
    if (!mounted) return;
    _gen++;
    setState(() {
      _items.clear();
      _loading = false;
      _total = -1;
      _error = null;
    });
    await _more();
  }

  Future<void> _more() async {
    final c = _client;
    if (c == null || _loading || (_total >= 0 && _items.length >= _total)) return;
    final gen = _gen;
    setState(() => _loading = true);
    try {
      final r = await c.items(
        parentId: widget.libraryId,
        sort: _sort,
        filters: _filter,
        recursive: !widget.collection,
        includeTypes: widget.collection ? null : 'Movie,Series,BoxSet,Video,MusicVideo',
        start: _items.length,
        limit: 60,
      );
      if (!mounted || gen != _gen) return;
      setState(() {
        _items.addAll(r.items);
        _total = r.items.isEmpty
            ? _items.length
            : r.total > 0
            ? r.total
            : (r.items.length < 60 ? _items.length : -1);
      });
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _error = '$e');
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  Future<void> _pickSort() async {
    final s = await pickTv<LibrarySort>(context, title: '排序', selected: _sort, options: [for (final s in LibrarySort.values) (s, s.label, null)]);
    if (s == null || s == _sort) return;
    _sort = s;
    await app.settings.prefs.setString(_sortKey, s.name);
    await _reset();
  }

  Future<void> _pickFilter() async {
    final f = await pickTv<String>(
      context,
      title: '筛选',
      selected: _filter ?? '',
      options: [('', '全部', null), ('IsUnplayed', '未观看', null), ('IsPlayed', '已观看', null), ('IsFavorite', '收藏', null), ('IsResumable', '观看中', null)],
    );
    if (f == null) return;
    _filter = f.isEmpty ? null : f;
    await _reset();
  }

  void _open(MediaItem i) {
    final sid = _client!.server.id;
    if (i.isBoxSet) {
      context.push('/collection/${i.id}?title=${Uri.encodeComponent(i.name)}&server=$sid');
      return;
    }
    if (i.isFolder && !i.isSeries) {
      context.push('/library/${i.id}?title=${Uri.encodeComponent(i.name)}&server=$sid');
      return;
    }
    context.push('/detail/${i.id}?server=$sid');
  }

  @override
  Widget build(BuildContext context) {
    final c = _client;
    if (c == null) return const StateView(empty: '服务器不可用');
    final shape = _items.isNotEmpty ? shapeFor(_items.first) : CardShape.poster;
    final size = cardSize(context, shape);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, Tv.safeV, 0, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tv.safeH),
            child: Row(
              children: [
                Flexible(
                  child: Text(widget.title, style: context.type.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 12),
                if (_total >= 0) Text('$_total 项', style: context.type.caption),
                const Spacer(),
                if (_error != null && _items.isNotEmpty)
                  TvButton(
                    label: '重试加载',
                    compact: true,
                    onPressed: () {
                      setState(() => _error = null);
                      unawaited(_more());
                    },
                  ),
                TvButton(label: '排序：${_sort.label}', icon: FluentIcons.sort, compact: true, autofocus: true, onPressed: _pickSort),
                const SizedBox(width: 10),
                TvButton(label: _filter == null ? '筛选' : '已筛选', icon: FluentIcons.filter, compact: true, onPressed: _pickFilter),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _error != null && _items.isEmpty
                ? StateView(error: _error, onRetry: _reset)
                : _items.isEmpty && _loading
                ? const StateView(loading: true)
                : _items.isEmpty
                ? const StateView(empty: '这里还没有内容')
                : NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (_error == null && n.metrics.pixels > n.metrics.maxScrollExtent - 600) unawaited(_more());
                      return false;
                    },
                    child: GridView.builder(
                      clipBehavior: Clip.none,
                      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.gap, Tv.safeH, 60),
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: size.width + 16, mainAxisExtent: size.height + 64, crossAxisSpacing: 16, mainAxisSpacing: 16),
                      itemCount: _items.length,
                      itemBuilder: (ctx, i) {
                        // Short first page that does not scroll: prefetch once, not every rebuild.
                        if (i == _items.length - 1 && !_prefetchQueued) {
                          _prefetchQueued = true;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && _error == null) unawaited(_more().whenComplete(() => _prefetchQueued = false));
                          });
                        }
                        return MediaCard(item: _items[i], client: c, shape: shape, onPressed: () => _open(_items[i]));
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
