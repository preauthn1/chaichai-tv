import 'package:fluent_ui/fluent_ui.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/danmaku/danmaku_api.dart';
import 'settings_page.dart';

/// Danmaku API list (max 5, matched in order). Long URLs are usually entered on the
/// phone; the TV can toggle, reorder, test, delete and edit.
class DanmakuSourcesPage extends StatefulWidget {
  const DanmakuSourcesPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<DanmakuSourcesPage> createState() => _DanmakuSourcesPageState();
}

class _DanmakuSourcesPageState extends State<DanmakuSourcesPage> {
  final _test = <int, String>{};
  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    app.addListener(_r);
  }

  @override
  void dispose() {
    app.removeListener(_r);
    super.dispose();
  }

  void _r() {
    if (mounted) setState(() {});
  }

  Future<void> _save(List<DanmakuSource> l) async {
    await app.setDanmakuSources(l);
    if (mounted) setState(() {});
  }

  Future<void> _testOne(int i, DanmakuSource s) async {
    setState(() => _test[i] = '测试中…');
    final api = app.danmakuApi(s);
    final sw = Stopwatch()..start();
    try {
      final r = await api.searchEpisodes('进击的巨人').timeout(const Duration(seconds: 12));
      if (mounted) setState(() => _test[i] = '可用 · ${sw.elapsedMilliseconds} ms · ${r.length} 条结果');
    } catch (e) {
      if (mounted) setState(() => _test[i] = '失败：$e');
    } finally {
      api.close();
    }
  }

  Future<void> _edit(int? index) async {
    final list = [...app.danmakuSources];
    final cur = index == null ? null : list[index];
    final name = await editTextTv(context, app: app, title: '名称', initial: cur?.name ?? '');
    if (name == null || !mounted) return;
    final url = await editTextTv(context, app: app, title: 'API 地址', initial: cur?.url ?? 'https://');
    if (url == null) return;
    final u = Uri.tryParse(url.trim());
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) {
      app.toast('地址无效，需要以 http:// 或 https:// 开头', error: true);
      return;
    }
    final n = DanmakuSource(name: name.trim().isEmpty ? u.host : name.trim(), url: url.trim(), enabled: cur?.enabled ?? true);
    if (index == null) {
      list.add(n);
    } else {
      list[index] = n;
    }
    await _save(list);
  }

  Future<void> _menu(int i) async {
    final list = [...app.danmakuSources];
    final s = list[i];
    final a = await pickTv<String>(
      context,
      title: s.name,
      options: [
        ('toggle', s.enabled ? '停用' : '启用', null),
        ('test', '测试连接', null),
        ('edit', '编辑', null),
        if (i > 0) ('up', '上移', null),
        if (i < list.length - 1) ('down', '下移', null),
        ('delete', '删除', null),
      ],
    );
    switch (a) {
      case 'toggle':
        list[i] = DanmakuSource(name: s.name, url: s.url, enabled: !s.enabled);
        await _save(list);
      case 'test':
        await _testOne(i, s);
      case 'edit':
        await _edit(i);
      case 'up':
        list.insert(i - 1, list.removeAt(i));
        await _save(list);
      case 'down':
        list.insert(i + 1, list.removeAt(i));
        await _save(list);
      case 'delete':
        if (mounted && await confirmTv(context, '删除弹幕 API', '删除「${s.name}」？', ok: '删除', danger: true)) {
          list.removeAt(i);
          await _save(list);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final list = app.danmakuSources;
    return SettingsFrame(
      title: '弹幕 API（${list.length}/$maxDanmakuSources）',
      phonePurpose: 'danmaku',
      actions: [if (list.length < maxDanmakuSources) TvButton(label: '新增', icon: FluentIcons.add, compact: true, autofocus: list.isEmpty, onPressed: () => _edit(null))],
      child: ListView(
        padding: const EdgeInsets.only(bottom: Tv.safeV),
        children: [
          Text('兼容弹弹play v2 接口（自建 danmu_api、misaka_danmu_server 等），播放时按顺序匹配，第一个匹配成功的源生效。官方 api.dandanplay.net 需在「设置 > 弹幕」中填写 AppId 与 AppSecret。', style: context.type.caption),
          const SizedBox(height: Tv.gap),
          if (list.isEmpty)
            PadVertical(
              40,
              child: Center(child: Text('还没有弹幕 API，用手机扫码添加更方便', style: context.type.body)),
            ),
          for (var i = 0; i < list.length; i++)
            PadBottom(
              10,
              child: TvFocusable(
                autofocus: i == 0,
                scale: 1.02,
                onPressed: () => _menu(i),
                builder: (c, f) => Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: f ? p.surfaceRaised : p.surface,
                    borderRadius: BorderRadius.circular(Tv.radius),
                    border: Border.all(color: p.stroke),
                  ),
                  child: Row(
                    children: [
                      Text('${i + 1}', style: context.type.subtitle?.copyWith(color: p.accent)),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(list[i].name, style: context.type.bodyStrong),
                            Text(list[i].url, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption),
                            if (_test[i] != null)
                              Text(_test[i]!, style: context.type.caption?.copyWith(color: _test[i]!.startsWith('可用') ? Palette.success : (_test[i]!.startsWith('失败') ? Palette.danger : null))),
                          ],
                        ),
                      ),
                      Text(list[i].enabled ? '已启用' : '已停用', style: context.type.caption?.copyWith(color: list[i].enabled ? Palette.success : p.textSecondary)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
