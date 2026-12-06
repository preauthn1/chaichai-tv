import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';
import 'package:android_tv_text_field/native_textfield_tv.dart';
import 'package:settings_ui/settings_ui.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/store/settings.dart';

/// Pages that are not plain registry sections get their own routes.
const _extraEntries = <(String, String, String, IconData)>[
  ('/settings/danmaku-sources', '弹幕 API', '最多 5 个弹弹play 兼容源，按顺序匹配', FluentIcons.chat),
  ('/settings/mihomo', 'mihomo 节点', '仅本应用使用，不开 VPN、不改系统代理', FluentIcons.globe),
  ('/settings/fonts', '字幕字体', '用手机上传 ttf / otf / ttc', FluentIcons.font),
  ('/settings/backup', '备份与恢复', 'WebDAV 同步、本地备份、清除播放记忆', FluentIcons.cloud_upload),
  ('/settings/trakt', 'Trakt 授权', '扫码授权，同步观看进度', FluentIcons.sync),
  ('/phone?purpose=settings', '手机控制', '扫码后在手机上修改全部设置', FluentIcons.q_r_code),
  ('/settings/about', '关于与更新', '版本、检查更新', FluentIcons.info),
];

IconData _sectionIcon(String icon) => switch (icon) {
  'color' => FluentIcons.color,
  'home' => FluentIcons.home,
  'play' => FluentIcons.play,
  'chip' => FluentIcons.processing,
  'list' => FluentIcons.bulleted_list,
  'cc' => FluentIcons.closed_caption,
  'chat' => FluentIcons.chat,
  'skip' => FluentIcons.fast_forward,
  'globe' => FluentIcons.globe,
  'sync' => FluentIcons.sync,
  'cloud' => FluentIcons.cloud,
  'cast' => FluentIcons.t_v_monitor,
  'phone' => FluentIcons.cell_phone,
  _ => FluentIcons.info,
};

SettingsThemeData _settingsTheme(Palette p) => SettingsThemeData(
  settingsListBackground: const Color(0x00000000),
  settingsSectionBackground: p.surface.withValues(alpha: .88),
  titleTextColor: p.accent,
  settingsTileTextColor: p.text,
  tileDescriptionTextColor: p.textSecondary,
  trailingTextColor: p.textSecondary,
  leadingIconsColor: p.text,
  dividerColor: p.stroke,
  tileHighlightColor: p.surfaceRaised,
  inactiveTitleColor: p.textSecondary,
  inactiveSubtitleColor: p.textSecondary,
);

/// Shared frame for all settings pages: title row with phone shortcut, then content.
class SettingsFrame extends StatelessWidget {
  const SettingsFrame({required this.title, required this.child, this.actions = const [], this.phonePurpose = 'settings', super.key});
  final String title;
  final Widget child;
  final List<Widget> actions;
  final String? phonePurpose;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(title, style: context.type.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            for (final a in actions) PadLeft(10, child: a),
            if (phonePurpose != null)
              PadLeft(
                10,
                child: TvButton(label: '用手机设置', icon: FluentIcons.q_r_code, compact: true, onPressed: () => context.push('/phone?purpose=$phonePurpose')),
              ),
          ],
        ),
        const SizedBox(height: Tv.gap),
        Expanded(child: child),
      ],
    ),
  );
}

CustomSettingsTile _remoteTile(BuildContext context, SettingsTile tile, {bool autofocus = false}) => CustomSettingsTile(
  key: tile.key,
  child: TvFocusable(
    autofocus: autofocus,
    scale: 1,
    onPressed: () => tile.onPressed?.call(context),
    builder: (_, _) => IgnorePointer(child: tile),
  ),
);

/// Top-level settings: one entry per registry section plus dedicated pages.
class SettingsPage extends StatelessWidget {
  const SettingsPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    var first = true;
    CustomSettingsTile entry(String route, String title, String? desc, IconData icon) {
      final af = first;
      first = false;
      return _remoteTile(
        context,
        SettingsTile.navigation(leading: Icon(icon, size: 20), title: Text(title), description: desc == null ? null : Text(desc), onPressed: (c) => c.push(route), key: ValueKey(route)),
        autofocus: af,
      );
    }

    return SettingsFrame(
      title: '设置',
      // A traversal group, not a FocusScope: a nested scope traps the D-Pad, so Up from
      // the first row could never reach the header buttons (用手机设置 / 恢复默认).
      child: FocusTraversalGroup(
        child: SettingsList(
          platform: DevicePlatform.windows,
          darkTheme: _settingsTheme(p),
          lightTheme: _settingsTheme(p),
          brightness: p.dark ? Brightness.dark : Brightness.light,
          contentPadding: const EdgeInsets.only(bottom: Tv.safeV),
          sections: [
            SettingsSection(
              title: const Text('常规'),
              tiles: [for (final s in settingSections.where((s) => s.id != 'about')) entry('/settings/s/${s.id}', s.title, _sectionSummary(app.settings, s.id), _sectionIcon(s.icon))],
            ),
            SettingsSection(title: const Text('更多'), tiles: [for (final e in _extraEntries) entry(e.$1, e.$2, e.$3, e.$4)]),
          ],
        ),
      ),
    );
  }
}

String? _sectionSummary(Settings s, String id) => switch (id) {
  'appearance' => '主题、卡片大小、时钟与网速',
  'home' => '首页行、媒体库排序、聚合视界',
  'playback' => '内核、直放/转码、倍速、自动下一集',
  'decoder' => '硬解、音频直通、帧率匹配、缓冲',
  'versions' => '版本、音轨、字幕优先级与记忆',
  'subtitle' => '字号、颜色、延迟、在线字幕',
  'danmaku' => s.b('dm.enabled') ? '已开启 · 字号、速度、透明度、屏蔽词' : '已关闭',
  'skip' => '自动跳过片头片尾',
  'network' => switch (s.s('net.mode')) {
    'proxy' => '自定义代理',
    'mihomo' => 'mihomo 节点',
    _ => '直连',
  },
  'trakt' => s.b('trakt.enabled') ? '已开启' : '未开启',
  'webdav' => s.s('webdav.url').isEmpty ? '未配置' : s.s('webdav.url'),
  'dlna' => s.b('dlna.enabled') ? '已开启 · ${s.s('dlna.name')}' : '已关闭',
  'console' => '二维码配对、空闲关闭、输入方式',
  _ => null,
};

/// One registry section rendered with settings_ui. Toggles switch in place; choices
/// and numbers open a side picker; text and secrets are edited on the TV or the phone.
class SettingsSectionPage extends StatefulWidget {
  const SettingsSectionPage({required this.app, required this.svc, required this.section, super.key});
  final AppState app;
  final Services svc;
  final String section;
  @override
  State<SettingsSectionPage> createState() => _SettingsSectionPageState();
}

class _SettingsSectionPageState extends State<SettingsSectionPage> {
  Settings get s => widget.app.settings;

  @override
  void initState() {
    super.initState();
    _sig = _signature();
    s.addListener(_r);
  }

  @override
  void dispose() {
    s.removeListener(_r);
    super.dispose();
  }

  String? _sig;

  /// Only values shown in this section (plus visibility dependencies) matter. Playback memory
  /// and phone writes to other sections must not rebuild the whole settings list.
  String _signature() {
    final keys = <String>{};
    for (final d in settingDefs) {
      if (d.section != widget.section) continue;
      keys.add(d.key);
      final v = d.visibleIf;
      if (v != null) keys.add(v.substring(0, v.indexOf('=')));
    }
    return [
      for (final k in keys)
        if (settingIndex.containsKey(k)) '$k=${s.get<Object>(k)}',
    ].join('\u0001');
  }

  void _r() {
    final next = _signature();
    if (next == _sig || !mounted) return;
    _sig = next;
    setState(() {});
  }

  bool _visible(SettingDef d) {
    final v = d.visibleIf;
    if (v == null) return true;
    final i = v.indexOf('=');
    return s.s(v.substring(0, i)) == v.substring(i + 1);
  }

  Future<void> _set(SettingDef d, Object? v) async {
    final err = await s.set(d.key, v);
    if (err != null) widget.app.toast(err, error: true);
  }

  String _display(SettingDef d) {
    final v = s.get<Object>(d.key);
    switch (d.kind) {
      case SettingKind.choice:
        return d.options.firstWhere((o) => '${o.value}' == '$v', orElse: () => SettingOption(v, '$v')).label;
      case SettingKind.number:
        final n = v as num;
        final t = n is double && n != n.roundToDouble() ? n.toStringAsFixed(2) : '${n.round()}';
        return d.unit == null ? t : '$t ${d.unit}';
      case SettingKind.secret:
        return '$v'.isEmpty ? '未设置' : '已设置';
      case SettingKind.text:
        final t = '$v';
        return t.isEmpty ? '未设置' : (t.length > 32 ? '${t.substring(0, 32)}…' : t);
      case SettingKind.toggle:
        return '';
    }
  }

  Future<void> _edit(SettingDef d) async {
    switch (d.kind) {
      case SettingKind.toggle:
        await _set(d, !s.b(d.key));
      case SettingKind.choice:
        final v = await pickTv<Object>(context, title: d.label, options: [for (final o in d.options) (o.value, o.label, null)], selected: s.get<Object>(d.key));
        if (v != null) await _set(d, v);
      case SettingKind.number:
        final cur = s.get<num>(d.key);
        if (d.key == 'proxy.port') {
          final text = await editTextTv(context, app: widget.app, title: d.label, initial: '$cur');
          if (text != null) {
            final port = int.tryParse(text);
            if (port == null || port < 1 || port > 65535) {
              widget.app.toast('请输入 1 至 65535 的端口', error: true);
            } else {
              await _set(d, port);
            }
          }
          return;
        }
        final step = d.step ?? 1;
        final min = d.min ?? 0, max = d.max ?? 100;
        final count = ((max - min) / step).floor() + 1;
        // Long ranges are thinned so the side sheet stays navigable with the remote.
        final every = count > 60 ? (count / 60).ceil() : 1;
        final values = <num>[for (var i = 0; i < count; i += every) min + i * step];
        if (!values.any((v) => (v - cur).abs() < step / 2)) {
          values
            ..add(cur)
            ..sort();
        }
        String label(num v) {
          final t = v is double && step < 1 ? v.toStringAsFixed(step < .1 ? 2 : 1) : '${v.round()}';
          return d.unit == null ? t : '$t ${d.unit}';
        }

        final nearest = values.reduce((a, b) => (a - cur).abs() <= (b - cur).abs() ? a : b);
        final v = await pickTv<num>(context, title: d.label, options: [for (final v in values) (v, label(v), v == d.defaultValue ? '默认' : null)], selected: nearest);
        if (v != null) await _set(d, v);
      case SettingKind.text:
      case SettingKind.secret:
        final v = await editTextTv(
          context,
          app: widget.app,
          title: d.label,
          initial: d.kind == SettingKind.secret ? '' : s.s(d.key),
          secret: d.kind == SettingKind.secret,
          helper: d.help,
          multiline: d.multiline,
        );
        if (v != null) await _set(d, v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final sec = settingSections.firstWhere((x) => x.id == widget.section, orElse: () => settingSections.first);
    final defs = settingDefs.where((d) => d.section == sec.id && _visible(d)).toList();
    final tiles = <AbstractSettingsTile>[
      for (final d in defs)
        _remoteTile(
          context,
          d.kind == SettingKind.toggle
              ? SettingsTile.switchTile(
                  initialValue: s.b(d.key),
                  onToggle: (v) => _set(d, v),
                  onPressed: (_) => _set(d, !s.b(d.key)),
                  title: Text(d.label),
                  key: ValueKey(d.key),
                  description: d.help == null ? null : Text(d.help!),
                )
              : SettingsTile.navigation(key: ValueKey(d.key), title: Text(d.label), value: Text(_display(d)), description: d.help == null ? null : Text(d.help!), onPressed: (_) => _edit(d)),
          autofocus: d == defs.first,
        ),
    ];
    final links = <SettingsTile>[
      if (sec.id == 'danmaku') SettingsTile.navigation(leading: const Icon(FluentIcons.chat), title: const Text('弹幕 API 列表'), onPressed: (c) => c.push('/settings/danmaku-sources')),
      if (sec.id == 'network') SettingsTile.navigation(leading: const Icon(FluentIcons.globe), title: const Text('mihomo 节点与订阅'), onPressed: (c) => c.push('/settings/mihomo')),
      if (sec.id == 'subtitle') SettingsTile.navigation(leading: const Icon(FluentIcons.font), title: const Text('字幕字体管理'), onPressed: (c) => c.push('/settings/fonts')),
      if (sec.id == 'trakt') SettingsTile.navigation(leading: const Icon(FluentIcons.sync), title: const Text('Trakt 授权'), onPressed: (c) => c.push('/settings/trakt')),
      if (sec.id == 'webdav') SettingsTile.navigation(leading: const Icon(FluentIcons.cloud_upload), title: const Text('立即备份 / 恢复'), onPressed: (c) => c.push('/settings/backup')),
      if (sec.id == 'console') SettingsTile.navigation(leading: const Icon(FluentIcons.q_r_code), title: const Text('显示二维码'), onPressed: (c) => c.push('/phone?purpose=settings')),
    ];
    return SettingsFrame(
      title: sec.title,
      actions: [TvButton(label: '恢复默认', compact: true, onPressed: () => _reset(defs))],
      // A traversal group, not a FocusScope: a nested scope traps the D-Pad, so Up from
      // the first row could never reach the header buttons (用手机设置 / 恢复默认).
      child: FocusTraversalGroup(
        child: SettingsList(
          platform: DevicePlatform.windows,
          darkTheme: _settingsTheme(p),
          lightTheme: _settingsTheme(p),
          brightness: p.dark ? Brightness.dark : Brightness.light,
          contentPadding: const EdgeInsets.only(bottom: Tv.safeV),
          sections: [
            SettingsSection(tiles: tiles),
            if (links.isNotEmpty) SettingsSection(title: const Text('相关'), tiles: [for (final link in links) _remoteTile(context, link)]),
          ],
        ),
      ),
    );
  }

  Future<void> _reset(List<SettingDef> defs) async {
    if (!await confirmTv(context, '恢复默认', '把「${settingSections.firstWhere((x) => x.id == widget.section).title}」的设置恢复为默认值？密码类设置不受影响。')) return;
    await s.setMany({for (final d in defs.where((d) => d.kind != SettingKind.secret)) d.key: d.defaultValue});
    widget.app.toast('已恢复默认');
  }
}

/// Edits a short text value on the TV; for anything long, offers the phone.
Future<String?> editTextTv(BuildContext context, {required AppState app, required String title, String initial = '', bool secret = false, String? helper, bool multiline = false}) {
  final ctl = NativeTextFieldController(text: initial);
  return showTvDialog<String>(
    context,
    title: title,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TvField(
          label: title,
          controller: ctl,
          secret: secret,
          lines: multiline ? 4 : 1,
          autofocus: true,
          nativeInput: app.settings.s('input.mode') == 'native',
          placeholder: secret ? '留空保持不变' : null,
          helper: helper ?? '遥控器输入不便时，可在右上角「用手机设置」中填写',
        ),
      ],
    ),
    actions: (c) => [
      TvButton(
        label: '保存',
        primary: true,
        onPressed: () {
          final t = ctl.text;
          Navigator.of(c).pop(secret && t.isEmpty ? null : t);
        },
      ),
      TvButton(label: '取消', onPressed: () => Navigator.of(c).pop()),
    ],
  ).whenComplete(() => scheduleMicrotask(ctl.dispose));
}
