import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import 'mihomo_service.dart';
import 'settings_page.dart';

/// mihomo status, boundary, groups and node selection on the TV. Subscriptions and
/// YAML are entered from the phone console.
class MihomoPage extends StatefulWidget {
  const MihomoPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<MihomoPage> createState() => _MihomoPageState();
}

class _MihomoPageState extends State<MihomoPage> {
  MihomoService get m => widget.svc.mihomo;
  List<Map<String, dynamic>>? _groups;
  List<Map<String, dynamic>> _nodes = const [];
  List<Map<String, dynamic>> _providers = const [];
  String? _hint;
  Timer? _retry;
  final _delay = <String, int>{};
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    m.addListener(_onCore);
    unawaited(_load());
  }

  @override
  void dispose() {
    _retry?.cancel();
    m.removeListener(_onCore);
    super.dispose();
  }

  void _onCore() {
    if (mounted) setState(() {});
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!m.running) {
      if (mounted) setState(() => _groups = null);
      return;
    }
    try {
      final r = await m.proxies();
      if (!mounted) return;
      setState(() {
        _groups = (r['groups'] as List).cast<Map<String, dynamic>>();
        _nodes = (r['nodes'] as List).cast<Map<String, dynamic>>();
        _providers = (r['providers'] as List).cast<Map<String, dynamic>>();
        _hint = r['hint'] as String?;
        _err = null;
      });
      // A subscription is pulled in the background; keep re-reading until nodes appear.
      _retry?.cancel();
      if (_nodes.isEmpty) _retry = Timer(const Duration(seconds: 3), () => unawaited(_load()));
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
  }

  Future<void> _run(Future<void> Function() f, [String? ok]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      if (ok != null) widget.app.toast(ok);
    } catch (e) {
      widget.app.toast('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, dynamic>? get _mainSelector {
    final sel = _groups?.where((g) => g['selectable'] == true).toList() ?? const [];
    final names = {for (final n in _nodes) n['name']};
    return sel.where((g) => (g['all'] as List).any((n) => names.contains((n as Map)['name']))).firstOrNull ?? sel.firstOrNull;
  }

  Future<void> _pickNode(String name) async {
    final g = _mainSelector;
    if (g == null) {
      widget.app.toast('当前配置没有可手动选择的策略组', error: true);
      return;
    }
    if (!(g['all'] as List).any((n) => (n as Map)['name'] == name)) {
      widget.app.toast('「${g['name']}」里没有这个节点', error: true);
      return;
    }
    await _run(() async {
      await m.select('${g['name']}', name);
      await _load();
    }, '已切换到 $name');
  }

  Future<void> _pick(Map<String, dynamic> g) async {
    final all = (g['all'] as List).cast<Map>();
    if (g['selectable'] != true) {
      widget.app.toast(g['empty'] == true ? '「${g['name']}」里还没有节点' : '「${g['name']}」是自动组，当前使用 ${g['now']}');
      return;
    }
    final v = await pickTv<String>(
      context,
      title: '${g['name']}',
      selected: g['now'] as String?,
      options: [
        for (final n in all) ('${n['name']}', '${n['name']}', [n['type'], if ((_delay['${n['name']}'] ?? n['delay']) case final int d when d > 0) '$d ms'].join(' · ')),
      ],
    );
    if (v == null) return;
    await _run(() async {
      await m.select('${g['name']}', v);
      await _load();
    }, '已切换到 $v');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final s = widget.app.settings;
    final d = m.describe();
    final netMode = s.s('net.mode');
    return SettingsFrame(
      title: 'mihomo 节点',
      phonePurpose: 'mihomo',
      actions: [
        if (m.running) ...[
          TvButton(
            label: '测速',
            icon: FluentIcons.speed_high,
            compact: true,
            onPressed: _busy || _groups == null
                ? null
                : () => _run(() async {
                    for (final g in _groups!) {
                      final r = await m.groupDelay('${g['name']}');
                      (r['delays'] as Map).forEach((k, v) => _delay['$k'] = (v as num).toInt());
                    }
                    if (mounted) setState(() {});
                  }, '测速完成'),
          ),
          TvButton(
            label: '更新订阅',
            icon: FluentIcons.refresh,
            compact: true,
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await m.updateSubscription();
                    await _load();
                  }, '订阅已更新'),
          ),
          TvButton(label: '停止', compact: true, onPressed: _busy ? null : () => _run(m.stop)),
        ] else
          TvButton(label: '启动', icon: FluentIcons.play, primary: true, compact: true, autofocus: true, onPressed: _busy ? null : () => _run(m.start)),
      ],
      child: ListView(
        padding: const EdgeInsets.only(bottom: Tv.safeV),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(Tv.radius),
              border: Border.all(color: p.stroke),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(m.running ? FluentIcons.completed_solid : FluentIcons.circle_ring, color: m.running ? Palette.success : p.textSecondary, size: 18),
                    const SizedBox(width: 8),
                    Text(m.running ? '运行中 · ${m.coreVersion ?? mihomoVersion}' : '未运行 · 内置 $mihomoVersion', style: context.type.bodyStrong),
                    const Spacer(),
                    Text(switch (netMode) {
                      'mihomo' => '应用出口：mihomo 节点',
                      'proxy' => '应用出口：自定义代理',
                      _ => '应用出口：直连',
                    }, style: context.type.caption),
                  ],
                ),
                const SizedBox(height: 6),
                Text('只给本应用自己的请求使用：本机端口带随机密码，不开启 VPN，不修改系统代理，不监听局域网，TUN 关闭。', style: context.type.caption),
                if (d['subscriptionHost'] != null || d['yamlSet'] == true) Text('配置来源：${d['source'] == 'yaml' ? '自定义 YAML' : '订阅 ${d['subscriptionHost'] ?? ''}'}', style: context.type.caption),
                if (m.error != null)
                  PadTop(
                    6,
                    child: Text(
                      m.error!,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.caption?.copyWith(color: Palette.danger),
                    ),
                  ),
                if (netMode != 'mihomo')
                  PadTop(
                    10,
                    child: TvButton(label: '把应用出口切换为 mihomo', compact: true, onPressed: () => s.set('net.mode', 'mihomo')),
                  ),
                if (d['subscriptionSet'] != true && d['yamlSet'] != true)
                  PadTop(
                    10,
                    child: TvButton(label: '扫码填写订阅', icon: FluentIcons.q_r_code, primary: true, compact: true, onPressed: () => context.push('/phone?purpose=mihomo')),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Tv.gap),
          if (_err != null) Text(_err!, style: context.type.caption?.copyWith(color: Palette.danger)),
          if (m.running && _groups != null) ...[
            if (_providers.isNotEmpty) PadBottom(8, child: Text([for (final pv in _providers) '${pv['name']}：${pv['count']} 个节点'].join('　'), style: context.type.caption)),
            if (_nodes.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(Tv.radius),
                  border: Border.all(color: Palette.warning),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 18, height: 18, child: ProgressRing(strokeWidth: 2.5)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(_hint ?? '正在加载节点…', maxLines: 4, overflow: TextOverflow.ellipsis, style: context.type.body),
                    ),
                  ],
                ),
              )
            else ...[
              Text('节点（${_nodes.length}）${_mainSelector == null ? '' : ' · 选择后用于「${_mainSelector!['name']}」'}', style: context.type.subtitle),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final n in _nodes)
                    _NodeTile(
                      name: '${n['name']}',
                      type: '${n['type']}',
                      delay: _delay['${n['name']}'] ?? (n['delay'] as int?),
                      selected: _mainSelector?['now'] == n['name'],
                      onPressed: () => _pickNode('${n['name']}'),
                    ),
                ],
              ),
              const SizedBox(height: Tv.gapLarge),
              Text('策略组', style: context.type.subtitle),
              const SizedBox(height: 10),
            ],
            for (final g in _groups!)
              PadBottom(
                10,
                child: TvFocusable(
                  scale: 1.02,
                  onPressed: () => _pick(g),
                  builder: (c, f) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: f ? p.surfaceRaised : p.surface,
                      borderRadius: BorderRadius.circular(Tv.radius),
                      border: Border.all(color: p.stroke),
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text('${g['name']}', style: context.type.bodyStrong)),
                        Text(g['selectable'] == true ? '手动  ' : '自动  ', style: context.type.caption),
                        Flexible(
                          child: Text(
                            g['empty'] == true ? '暂无节点' : '${g['now'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.type.body?.copyWith(color: g['empty'] == true ? Palette.warning : p.accent),
                          ),
                        ),
                        if (_delay['${g['now']}'] case final int dl) Text('  $dl ms', style: context.type.caption),
                        const SizedBox(width: 8),
                        Icon(FluentIcons.chevron_right, size: 14, color: p.textSecondary),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _NodeTile extends StatelessWidget {
  const _NodeTile({required this.name, required this.type, required this.delay, required this.selected, required this.onPressed});
  final String name, type;
  final int? delay;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final d = delay;
    return TvFocusable(
      scale: 1.04,
      onPressed: onPressed,
      semanticLabel: name,
      builder: (c, f) => Container(
        width: 200,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: f ? p.surfaceRaised : p.surface,
          borderRadius: BorderRadius.circular(Tv.radius),
          border: Border.all(color: selected ? p.accent : p.stroke, width: selected ? 2 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.bodyStrong),
            const SizedBox(height: 2),
            Row(
              children: [
                Expanded(
                  child: Text(type, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption),
                ),
                if (d != null) Text(d > 0 ? '$d ms' : '超时', style: context.type.caption?.copyWith(color: d <= 0 ? Palette.danger : (d < 300 ? Palette.success : Palette.warning))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
