import 'dart:async';

import 'package:android_tv_text_field/native_textfield_tv.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/extra/icon_library.dart';
import '../common/media_card.dart';

/// 更换图标: left column lists icon libraries, right side is a grid of icons.
/// Remote: Up/Down picks a library, Right enters the grid, OK applies the icon.
class ServerIconPage extends StatefulWidget {
  const ServerIconPage({required this.app, required this.svc, required this.serverId, super.key});
  final AppState app;
  final Services svc;
  final String serverId;
  @override
  State<ServerIconPage> createState() => _ServerIconPageState();
}

class _ServerIconPageState extends State<ServerIconPage> {
  final _filter = NativeTextFieldController();
  final _gridScroll = ScrollController();
  late List<IconSource> _sources;
  int _sel = 0;
  IconLibrary? _lib;
  String? _error;
  bool _loading = false;
  int _gen = 0;
  Timer? _focusTimer;
  String _q = '';

  AppState get app => widget.app;
  IconLibraryService get lib => widget.svc.icons;

  @override
  void initState() {
    super.initState();
    _sources = lib.sources;
    _filter.addListener(_onFilter);
    app.settings.addListener(_onSettings);
    final last = app.settings.prefs.getString('icons.lastLibrary');
    final i = _sources.indexWhere((s) => s.url == last);
    _sel = i < 0 ? 0 : i;
    unawaited(_load());
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _filter.removeListener(_onFilter);
    app.settings.removeListener(_onSettings);
    _filter.dispose();
    _gridScroll.dispose();
    super.dispose();
  }

  void _onSettings() {
    final next = lib.sources;
    if (next.length == _sources.length && next.every((s) => _sources.any((o) => o.url == s.url))) return;
    final cur = _sources[_sel].url;
    setState(() {
      _sources = next;
      final i = _sources.indexWhere((s) => s.url == cur);
      _sel = i < 0 ? _sources.length - 1 : i;
    });
    if (_sources[_sel].url != cur) unawaited(_load());
  }

  void _onFilter() {
    if (_filter.text == _q) return;
    setState(() => _q = _filter.text);
    if (_gridScroll.hasClients) _gridScroll.jumpTo(0);
  }

  Future<void> _load({bool refresh = false}) async {
    final gen = ++_gen;
    final src = _sources[_sel];
    setState(() {
      _loading = true;
      _error = null;
      if (refresh || _lib?.url != src.url) _lib = null;
    });
    unawaited(app.settings.prefs.setString('icons.lastLibrary', src.url));
    try {
      final l = await lib.load(src.url, refresh: refresh, title: src.title);
      if (!mounted || gen != _gen) return;
      setState(() {
        _lib = l;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _error = '$e'.replaceFirst('Exception: ', '').replaceFirst('FormatException: ', '');
      });
    }
  }

  void _select(int i) {
    if (i == _sel) return;
    setState(() => _sel = i);
    if (_gridScroll.hasClients) _gridScroll.jumpTo(0);
    unawaited(_load());
  }

  Future<void> _apply(IconEntry e) async {
    final s = app.servers.byId(widget.serverId);
    if (s == null) return;
    final ok = await confirmTv(context, '更换图标', '是否将图标「${e.name}」设置为「${s.title}」的服务器图标？', ok: '设置');
    if (!ok || !mounted) return;
    await app.servers.upsert(s.copyWith(iconUrl: e.url));
    app.toast('已更换「${s.title}」的图标');
    if (mounted) context.pop();
  }

  Future<void> _reset() async {
    final s = app.servers.byId(widget.serverId);
    if (s == null || s.iconUrl == null) return;
    await app.servers.upsert(s.copyWith(iconUrl: null));
    app.toast('已恢复默认图标');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final server = app.servers.byId(widget.serverId);
    if (server == null) return const StateView(empty: '服务器不存在');
    final icons = _lib?.filter(_q) ?? const <IconEntry>[];
    final native = app.settings.s('input.mode') == 'native';
    return Padding(
      // Bottom safe margin: overscanning TVs crop the last ~5 % of the picture.
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, Tv.safeV),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ServerAvatar(title: server.title, iconUrl: server.iconUrl, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Text('更换图标 · ${server.title}', style: context.type.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (server.iconUrl != null)
                PadLeft(
                  10,
                  child: TvButton(label: '恢复默认', compact: true, onPressed: _reset),
                ),
              PadLeft(
                10,
                child: TvButton(label: '刷新', icon: FluentIcons.refresh, compact: true, onPressed: () => _load(refresh: true)),
              ),
              PadLeft(
                10,
                child: TvButton(label: '用手机添加图标库', icon: FluentIcons.q_r_code, compact: true, onPressed: () => context.push('/phone?purpose=icons')),
              ),
            ],
          ),
          const SizedBox(height: Tv.gap),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 210,
                  child: FocusTraversalGroup(
                    child: ListView.builder(
                      clipBehavior: Clip.hardEdge,
                      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
                      itemCount: _sources.length,
                      itemBuilder: (c, i) {
                        final s = _sources[i];
                        final on = i == _sel;
                        return PadBottom(
                          8,
                          child: TvFocusable(
                            autofocus: on,
                            scale: 1.02,
                            // Moving through the list previews each library after a short pause,
                            // so holding Down does not start a download per row.
                            onFocus: (f) {
                              _focusTimer?.cancel();
                              if (f) _focusTimer = Timer(const Duration(milliseconds: 350), () => mounted ? _select(i) : null);
                            },
                            onPressed: () => _select(i),
                            semanticLabel: s.title,
                            builder: (c, f) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: f ? p.surfaceRaised : (on ? p.surface : p.surface.withValues(alpha: .6)),
                                borderRadius: BorderRadius.circular(Tv.radius),
                                border: Border.all(color: on ? p.accent : p.stroke, width: on ? 2 : 1),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.bodyStrong),
                                  if (s.note != null) Text(s.note!, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: Tv.gapLarge),
                Expanded(
                  child: FocusTraversalGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TvField(label: '按名称过滤', controller: _filter, nativeInput: native, placeholder: '例如：emby、4K、樱花'),
                            ),
                            const SizedBox(width: 16),
                            Padding(
                              padding: const EdgeInsets.only(top: 22),
                              child: Text(_lib == null ? '' : (_q.isEmpty ? '${_lib!.icons.length} 个' : '${icons.length} / ${_lib!.icons.length}'), style: context.type.caption),
                            ),
                          ],
                        ),
                        if (_lib?.description.isNotEmpty == true)
                          PadTop(
                            6,
                            child: Text(_lib!.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption),
                          ),
                        const SizedBox(height: Tv.gap),
                        Expanded(
                          child: _error != null && _lib == null
                              ? StateView(error: _error, onRetry: () => _load(refresh: true))
                              : _lib == null || _loading && _lib == null
                              ? const StateView(loading: true)
                              : icons.isEmpty
                              ? const StateView(empty: '没有匹配的图标')
                              : GridView.builder(
                                  controller: _gridScroll,
                                  // Clip to the panel; the padding leaves room for the focused
                                  // tile's scale and glow so it is never cut off.
                                  clipBehavior: Clip.hardEdge,
                                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 116, mainAxisExtent: 128, crossAxisSpacing: 14, mainAxisSpacing: 14),
                                  itemCount: icons.length,
                                  itemBuilder: (c, i) => _IconTile(entry: icons[i], current: icons[i].url == server.iconUrl, onPressed: () => _apply(icons[i])),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.entry, required this.current, required this.onPressed});
  final IconEntry entry;
  final bool current;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return TvFocusable(
      scale: 1.05,
      onPressed: onPressed,
      semanticLabel: entry.name,
      visibleAlignment: 0.3,
      builder: (c, f) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: f ? p.surfaceRaised : p.surface,
          borderRadius: BorderRadius.circular(Tv.radius),
          border: Border.all(color: current ? p.accent : p.stroke, width: current ? 2 : 1),
        ),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    // Checkerboard-free neutral backing so transparent icons stay visible.
                    child: ColoredBox(
                      color: p.bg.withValues(alpha: .6),
                      child: NetImage(entry.url, fit: BoxFit.contain, placeholder: const SizedBox.shrink()),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: context.type.caption?.copyWith(color: f ? p.text : null),
            ),
          ],
        ),
      ),
    );
  }
}
