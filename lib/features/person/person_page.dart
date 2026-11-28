import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_state.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/models.dart';
import '../common/media_card.dart';

/// Person: photo, name, filmography.
class PersonPage extends StatefulWidget {
  const PersonPage({required this.app, required this.personId, required this.name, this.imageTag, super.key});
  final AppState app;
  final String personId, name;
  final String? imageTag;
  @override
  State<PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<PersonPage> {
  List<MediaItem>? _items;
  MediaItem? _person;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = widget.app.client;
    if (c == null) return;
    try {
      final r = await Future.wait([c.byPerson(widget.personId), c.item(widget.personId).then<MediaItem?>((v) => v).catchError((_) => null)]);
      if (!mounted) return;
      setState(() {
        _items = r[0] as List<MediaItem>;
        _person = r[1] as MediaItem?;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.app.client;
    if (c == null) return const SizedBox.shrink();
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
                Text(widget.name, style: context.type.subtitle),
                if (_person?.premiereDate != null) Text('生日：${_person!.premiereDate!.split('T').first}', style: context.type.caption),
                if (_items != null) Text('${_items!.length} 个作品', style: context.type.caption),
                if ((_person?.overview ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_person!.overview!, maxLines: 8, overflow: TextOverflow.ellipsis, style: context.type.caption),
                  ),
              ],
            ),
          ),
          const SizedBox(width: Tv.gapLarge),
          Expanded(
            child: _error != null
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
                    itemBuilder: (ctx, i) => MediaCard(
                      item: _items![i],
                      client: c,
                      shape: CardShape.poster,
                      autofocus: i == 0,
                      onPressed: () => context.push('/detail/${_items![i].id}?server=${widget.app.servers.activeId}'),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
