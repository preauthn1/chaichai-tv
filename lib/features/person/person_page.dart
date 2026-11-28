import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_state.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/models.dart';
import '../../data/emby/emby_client.dart';
import '../common/media_card.dart';

/// Person: photo, name, filmography.
class PersonPage extends StatefulWidget {
  const PersonPage({required this.app, required this.personId, required this.name, this.imageTag, this.serverId, super.key});
  final AppState app;
  final String personId, name;
  final String? imageTag, serverId;
  @override
  State<PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<PersonPage> {
  List<MediaItem>? _items;
  MediaItem? _person;
  String? _error;
  bool _busy = false, _more = false;

  EmbyClient? _owned;
  EmbyClient? get _client => widget.serverId == null ? widget.app.client : _owned;

  @override
  void dispose() {
    _owned?.close();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final server = widget.serverId == null ? null : widget.app.servers.byId(widget.serverId!);
    if (server != null) _owned = widget.app.clientFor(server);
    _load();
  }

  Future<void> _load() async {
    final c = _client;
    if (c == null || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await Future.wait([
        c.personWorks(widget.personId, start: _items?.length ?? 0),
        _items != null ? Future.value(_person) : c.item(widget.personId).then<MediaItem?>((v) => v).catchError((_) => null),
      ]);
      if (!mounted) return;
      setState(() {
        _error = null;
        final page = r[0] as QueryResult;
        final existing = _items ??= [];
        final known = existing.map((i) => i.id).toSet();
        final added = page.items.where((i) => known.add(i.id)).toList();
        existing.addAll(added);
        _more = added.isNotEmpty && (page.total > 0 ? existing.length < page.total : page.items.length == 60);
        _person = r[1] as MediaItem?;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _client;
    if (c == null) return const StateView(empty: '服务器不可用');
    final size = cardSize(context, CardShape.poster);
    final photo = c.imageUrl(widget.personId, 'Primary', tag: widget.imageTag?.isEmpty == true ? null : widget.imageTag, maxWidth: 400);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 200,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(Tv.radius),
                  child: SizedBox(width: 200, height: 280, child: NetImage(photo, headers: c.mediaHeaders)),
                ),
                const SizedBox(height: 12),
                Text(widget.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.type.subtitle),
                if (_person?.premiereDate != null) Text('生日：${_person!.premiereDate!.split('T').first}', style: context.type.caption),
                if (_items != null) Text('${_items!.length} 个作品', style: context.type.caption),
                if (_more) TvButton(label: _error == null ? '更多作品' : '重试加载', compact: true, onPressed: _busy ? null : _load),
                if ((_person?.overview ?? '').isNotEmpty)
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_person!.overview!, maxLines: 8, overflow: TextOverflow.ellipsis, style: context.type.caption),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: Tv.gapLarge),
          Expanded(
            child: _error != null && _items == null
                ? StateView(error: _error, onRetry: _load)
                : _items == null
                ? const StateView(loading: true)
                : _items!.isEmpty
                ? const StateView(empty: '暂无作品')
                : GridView.builder(
                    clipBehavior: Clip.none,
                    padding: const EdgeInsets.only(bottom: 60, top: 8),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: size.width + 16, mainAxisExtent: size.height + 64, crossAxisSpacing: 16, mainAxisSpacing: 16),
                    itemCount: _items!.length,
                    itemBuilder: (ctx, i) =>
                        MediaCard(item: _items![i], client: c, shape: CardShape.poster, autofocus: i == 0, onPressed: () => context.push('/detail/${_items![i].id}?server=${c.server.id}')),
                  ),
          ),
        ],
      ),
    );
  }
}
