import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/models.dart';

/// Live TV channel grid. Selecting a channel opens the player, which requests a live
/// stream through PlaybackInfo and closes it on exit.
class LiveTvPage extends StatefulWidget {
  const LiveTvPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<LiveTvPage> createState() => _LiveTvPageState();
}

class _LiveTvPageState extends State<LiveTvPage> {
  List<MediaItem>? _items;
  String? _err;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final c = widget.app.client;
    if (c == null) {
      setState(() => _err = '未登录服务器');
      return;
    }
    setState(() => (_err = null, _items = null));
    try {
      final r = await c.liveTvChannels();
      if (mounted) setState(() => _items = r.items);
    } catch (e) {
      if (mounted) setState(() => _err = '获取直播频道失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = widget.app.client;
    final items = _items;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('直播频道', style: context.type.titleLarge),
              const SizedBox(width: 12),
              if (items != null) Text('${items.length} 个频道', style: context.type.caption),
              const Spacer(),
              TvButton(label: '刷新', icon: FluentIcons.refresh, compact: true, onPressed: _load),
            ],
          ),
          const SizedBox(height: Tv.gap),
          Expanded(
            child: _err != null
                ? StateView(error: _err, onRetry: _load)
                : items == null
                ? const StateView(loading: true)
                : items.isEmpty
                ? const StateView(empty: '暂无直播频道')
                : GridView.builder(
                    clipBehavior: Clip.none,
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, Tv.safeV),
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 280, mainAxisExtent: 96, crossAxisSpacing: 16, mainAxisSpacing: 16),
                    itemCount: items.length,
                    itemBuilder: (ctx, i) {
                      final ch = items[i];
                      final img = c?.imageUrl(ch.id, 'Primary', tag: ch.imageTags['Primary'], maxWidth: 160);
                      return TvFocusable(
                        autofocus: i == 0,
                        scale: 1.04,
                        onPressed: () => context.push('/player/${ch.id}?t=${DateTime.now().millisecondsSinceEpoch}'),
                        builder: (_, f) => Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: f ? p.surfaceRaised : p.surface,
                            borderRadius: BorderRadius.circular(Tv.radius),
                            border: Border.all(color: p.stroke),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 64,
                                height: 64,
                                child: img == null || ch.imageTags['Primary'] == null
                                    ? Center(child: Text(ch.channelNumber ?? '', style: context.type.subtitle))
                                    : NetImage(img, fit: BoxFit.contain, headers: c?.mediaHeaders),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text('${ch.channelNumber == null ? '' : '${ch.channelNumber}  '}${ch.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.bodyStrong),
                                    if (ch.currentProgram != null) Text(ch.currentProgram!.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.type.caption),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
