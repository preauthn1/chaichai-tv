import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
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
  String _number = '';
  Timer? _numberTimer;
  int _generation = 0;
  bool _loading = false, _more = false;
  @override
  void dispose() {
    _numberTimer?.cancel();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final label = event.logicalKey.keyLabel.replaceFirst('Numpad ', '');
    if (!RegExp(r'^[0-9]$').hasMatch(label)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      setState(() => _number = _number.length >= 5 ? label : '$_number$label');
      _numberTimer?.cancel();
      _numberTimer = Timer(const Duration(milliseconds: 1100), () => unawaited(_tune()));
    }
    return KeyEventResult.handled;
  }

  Future<void> _tune() async {
    final number = _number;
    final gen = _generation;
    while (mounted && _number == number && gen == _generation && ModalRoute.of(context)?.isCurrent == true) {
      final channel = _items?.where((c) => c.channelNumber == number).firstOrNull;
      if (channel != null) {
        setState(() => _number = '');
        _open(channel);
        return;
      }
      if (_loading || !_more || _err != null) break;
      await _load(reset: false);
    }
    if (!mounted || _number != number) return;
    setState(() => _number = '');
    if (gen == _generation && ModalRoute.of(context)?.isCurrent == true) widget.app.toast('找不到频道 $number');
  }

  void _open(MediaItem ch) => context.push('/player/${ch.id}?server=${widget.app.servers.activeId}&t=${DateTime.now().microsecondsSinceEpoch}');

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool reset = true}) async {
    if (!reset && (_loading || !_more)) return;
    final gen = reset ? ++_generation : _generation;
    final c = widget.app.client;
    if (c == null) {
      setState(() => _err = '未登录服务器');
      return;
    }
    setState(() {
      _loading = true;
      _err = null;
      if (reset) _items = null;
    });
    try {
      final r = await c.liveTvChannels(start: _items?.length ?? 0, limit: 60);
      if (!mounted || gen != _generation) return;
      setState(() {
        final existing = _items ??= [];
        final known = existing.map((ch) => ch.id).toSet();
        final next = r.items.where((ch) => known.add(ch.id)).toList();
        existing.addAll(next);
        _more = next.isNotEmpty && (r.total > 0 ? existing.length < r.total : r.items.length == 60);
      });
    } catch (e) {
      if (mounted && gen == _generation) setState(() => _err = '获取直播频道失败：$e');
    } finally {
      if (mounted && gen == _generation) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = widget.app.client;
    final items = _items;
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _onKey,
      child: Padding(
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
                if (_number.isNotEmpty) Text('频道 $_number', style: context.type.subtitle),
                if (items != null && _more) TvButton(label: _err == null ? '更多频道' : '重试加载', compact: true, onPressed: _loading ? null : () => _load(reset: false)),
                TvButton(autofocus: true, label: '刷新', icon: FluentIcons.refresh, compact: true, onPressed: _load),
              ],
            ),
            const SizedBox(height: Tv.gap),
            Expanded(
              child: _err != null && items == null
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
                          scale: 1.04,
                          onPressed: () => _open(ch),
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
      ),
    );
  }
}
