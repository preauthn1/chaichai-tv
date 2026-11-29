import 'dart:async';

import 'package:flutter/services.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/server_config.dart';
import '../common/media_card.dart';

enum PingStatus { unknown, testing, ok, fail }

class PingState {
  const PingState(this.status, [this.ms]);
  final PingStatus status;
  final int? ms;
}

/// Server list (entry page): pick, add, edit, reorder, delete, ping, logout,
/// switch backup route; aggregate-view entry; settings and phone-config entry.
class ServerListPage extends StatefulWidget {
  const ServerListPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<ServerListPage> createState() => _ServerListPageState();
}

class _ServerListPageState extends State<ServerListPage> {
  final _addFocus = FocusNode();
  final _cardFocus = <String, FocusNode>{};
  final _ping = <String, PingState>{};

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    app.servers.addListener(_r);
    unawaited(_pingAll());
    _focusCurrent();
  }

  /// Opening the list lands on the current server card. Grid children build after the
  /// header, so the shell's fallback would otherwise pick the first header button.
  void _focusCurrent([int attempts = 3]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final list = app.servers.servers;
      if (list.isEmpty) return;
      final id = app.servers.activeId ?? list.first.id;
      final node = _cardFocus[id];
      if (node?.context == null) {
        if (attempts > 0) _focusCurrent(attempts - 1);
        return;
      }
      final cur = FocusManager.instance.primaryFocus;
      if (cur != null && _cardFocus.values.contains(cur)) return;
      node!.requestFocus();
    });
  }

  @override
  void dispose() {
    app.servers.removeListener(_r);
    _addFocus.dispose();
    for (final n in _cardFocus.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _r() {
    if (!mounted) return;
    setState(() => _ping.removeWhere((id, _) => app.servers.byId(id) == null));
    // Removed cards still hold their nodes until the grid rebuilds; dispose afterwards.
    final gone = [
      for (final e in _cardFocus.entries)
        if (app.servers.byId(e.key) == null) e,
    ];
    for (final e in gone) {
      _cardFocus.remove(e.key);
    }
    if (gone.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final e in gone) {
          e.value.dispose();
        }
      });
    }
    if (app.servers.servers.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) _addFocus.requestFocus();
      });
    }
  }

  Future<void> _pingAll() async {
    final pending = app.servers.servers.iterator;
    Future<void> pingRemaining() async {
      while (mounted && pending.moveNext()) {
        await _pingOne(pending.current);
      }
    }

    await Future.wait(List.generate(3, (_) => pingRemaining()));
  }

  Future<void> _pingOne(ServerConfig s) async {
    if (!mounted) return;
    setState(() => _ping[s.id] = const PingState(PingStatus.testing));
    final sw = Stopwatch()..start();
    final c = app.clientFor(s);
    try {
      await c.publicInfo();
      if (mounted) setState(() => _ping[s.id] = PingState(PingStatus.ok, sw.elapsedMilliseconds));
    } catch (_) {
      if (mounted) setState(() => _ping[s.id] = const PingState(PingStatus.fail));
    } finally {
      c.close();
    }
  }

  Future<void> _open(ServerConfig s) async {
    if (!s.isLoggedIn) {
      try {
        app.toast('正在登录「${s.title}」…');
        s = await app.login(s);
      } catch (e) {
        app.toast('登录失败：$e', error: true);
        if (mounted) context.push('/servers/edit/${s.id}');
        return;
      }
    }
    await app.switchServer(s.id);
    await app.servers.upsert(s.copyWith(lastPlaybackAccessTime: DateTime.now().millisecondsSinceEpoch));
    if (mounted) context.go('/home');
  }

  Future<void> _menu(ServerConfig s) async {
    final routes = s.backupRoutes;
    final choice = await pickTv<String>(
      context,
      title: s.title,
      options: [
        ('open', '进入', s.displayAddress),
        ('edit', '编辑', null),
        ('icon', '更换图标', s.iconUrl == null ? '从图标库选择' : '已设置自定义图标'),
        if (routes.isNotEmpty) ('route', '切换线路', '当前：${s.activeRoute?.alias ?? '主线路'}'),
        ('ping', '测试连接', null),
        ('up', '上移', null),
        ('down', '下移', null),
        if (s.isLoggedIn) ('logout', '退出登录', null),
        ('delete', '删除', null),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'open':
        await _open(s);
      case 'edit':
        context.push('/servers/edit/${s.id}');
      case 'icon':
        context.push('/servers/icon/${s.id}');
      case 'route':
        final r = await pickTv<String>(
          context,
          title: '切换线路',
          selected: s.activeBackupRouteId ?? '',
          options: [('', '主线路', s.primaryEndpoint.display), for (final b in routes) (b.id, b.alias, '${b.endpoint.display}${b.directOnly ? ' · 仅直连' : ''}')],
        );
        if (r != null) {
          await app.switchRoute(s, r.isEmpty ? null : r);
          app.toast('已切换到 ${r.isEmpty ? '主线路' : routes.firstWhere((b) => b.id == r).alias}');
          final server = app.servers.byId(s.id);
          if (mounted && server != null) unawaited(_pingOne(server));
        }
      case 'ping':
        await _pingOne(s);
      case 'up':
        await app.servers.move(s.id, -1);
      case 'down':
        await app.servers.move(s.id, 1);
      case 'logout':
        await app.logout(s);
      case 'delete':
        if (await confirmTv(context, '确认删除', '删除服务器「${s.title}」？', ok: '删除', danger: true)) await app.servers.remove(s.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final list = app.servers.servers;
    final proxyMode = app.settings.s('net.mode');
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, Tv.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset('assets/brand/chaichai.png', width: 44, height: 44, filterQuality: FilterQuality.medium),
              ),
              const SizedBox(width: 12),
              Text('服务器', style: context.type.titleLarge),
              const SizedBox(width: 16),
              Text(switch (proxyMode) {
                'proxy' => '代理已启用',
                'mihomo' => 'mihomo 节点已启用',
                _ => '代理已禁用（仅直连）',
              }, style: context.type.caption),
              const Spacer(),
              if (app.settings.b('aggregate.entry') && list.length > 1)
                PadLeft(
                  10,
                  child: TvButton(label: '聚合视界', icon: FluentIcons.search_and_apps, onPressed: () => context.push('/aggregate')),
                ),
              PadLeft(
                10,
                child: TvButton(label: '扫码添加', icon: FluentIcons.q_r_code, onPressed: () => context.push('/phone?purpose=server')),
              ),
              PadLeft(
                10,
                child: TvButton(label: '添加服务器', focusNode: _addFocus, icon: FluentIcons.add, primary: list.isEmpty, autofocus: list.isEmpty, onPressed: () => context.push('/servers/add')),
              ),
              PadLeft(
                10,
                child: TvButton(label: '', icon: FluentIcons.settings, onPressed: () => context.push('/settings')),
              ),
            ],
          ),
          const SizedBox(height: Tv.gapLarge),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('还没有保存的服务器', style: context.type.subtitle),
                        const SizedBox(height: 8),
                        Text('用手机扫码填写地址和账号，比遥控器输入更方便', style: context.type.caption),
                      ],
                    ),
                  )
                : GridView.builder(
                    clipBehavior: Clip.none,
                    padding: const EdgeInsets.all(8),
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 300, mainAxisExtent: 112, crossAxisSpacing: 18, mainAxisSpacing: 18),
                    itemCount: list.length,
                    itemBuilder: (c, i) {
                      final s = list[i];
                      final ping = _ping[s.id] ?? const PingState(PingStatus.unknown);
                      final active = s.id == app.servers.activeId;
                      return TvFocusable(
                        focusNode: _cardFocus.putIfAbsent(s.id, () => FocusNode(debugLabel: 'server-${s.id}')),
                        autofocus: active || (app.servers.activeId == null && i == 0),
                        scale: 1.04,
                        onPressed: () => _open(s),
                        onLongPress: () => _menu(s),
                        onKey: (_, e) {
                          if (e.logicalKey != LogicalKeyboardKey.contextMenu) return KeyEventResult.ignored;
                          if (e is KeyDownEvent) unawaited(_menu(s));
                          return KeyEventResult.handled;
                        },
                        semanticLabel: s.title,
                        builder: (c, f) => Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: f ? p.surfaceRaised : p.surface.withValues(alpha: .85),
                            borderRadius: BorderRadius.circular(Tv.radius),
                            border: Border.all(color: active ? p.accent : p.stroke, width: active ? 2 : 1),
                          ),
                          child: Row(
                            children: [
                              ServerAvatar(title: s.title, iconUrl: s.iconUrl),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.bodyStrong),
                                    Text(s.isLoggedIn ? s.username : '未登录', maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption),
                                    Row(
                                      children: [
                                        _Dot(ping.status),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(switch (ping.status) {
                                            PingStatus.ok => '${ping.ms} ms',
                                            PingStatus.fail => '不通',
                                            PingStatus.testing => '测试中',
                                            _ => '',
                                          }, style: context.type.caption),
                                        ),
                                        if (s.activeRoute != null)
                                          Flexible(
                                            child: Text('  线路：${s.activeRoute!.alias}', maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              if (f) Icon(FluentIcons.more, size: 16, color: p.textSecondary),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Text('确认键进入，长按确认键打开菜单（编辑、切换线路、排序、删除）', style: context.type.caption),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.s);
  final PingStatus s;
  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: switch (s) {
        PingStatus.ok => Palette.success,
        PingStatus.fail => Palette.danger,
        PingStatus.testing => Palette.warning,
        _ => context.pal.textSecondary,
      },
    ),
  );
}
