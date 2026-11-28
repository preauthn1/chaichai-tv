import 'dart:async';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import 'settings_page.dart';

Widget _card(BuildContext context, {required List<Widget> children}) {
  final p = context.pal;
  return PadBottom(
    Tv.gap,
    child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(Tv.radius),
        border: Border.all(color: p.stroke),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    ),
  );
}

Widget qrBox(String data, {double size = 200}) => Container(
  padding: const EdgeInsets.all(10),
  decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(8)),
  child: QrImageView(data: data, size: size, padding: EdgeInsets.zero, backgroundColor: const Color(0xFFFFFFFF)),
);

// ------------------------------------------------------------------ fonts --
class FontsPage extends StatefulWidget {
  const FontsPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<FontsPage> createState() => _FontsPageState();
}

class _FontsPageState extends State<FontsPage> {
  @override
  void initState() {
    super.initState();
    widget.app.settings.addListener(_r);
    unawaited(widget.svc.fonts.load().then((_) => _r()));
  }

  @override
  void dispose() {
    widget.app.settings.removeListener(_r);
    super.dispose();
  }

  void _r() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.svc.fonts;
    final sel = widget.app.settings.s('sub.font');
    return SettingsFrame(
      title: '字幕字体',
      phonePurpose: 'fonts',
      actions: [TvButton(label: '刷新', icon: FluentIcons.refresh, compact: true, onPressed: () => f.load().then((_) => _r()))],
      child: ListView(
        children: [
          Text('用手机扫码上传 ttf / otf / ttc 字体（单个不超过 40 MB），ASS 特效字幕和普通字幕都会使用所选字体。', style: context.type.caption),
          const SizedBox(height: Tv.gap),
          PadBottom(
            8,
            child: _FontRow(name: '系统默认', selected: sel.isEmpty, autofocus: sel.isEmpty, onPressed: () => widget.app.settings.set('sub.font', '')),
          ),
          for (final n in f.names)
            PadBottom(
              8,
              child: _FontRow(
                name: n,
                selected: n == sel,
                autofocus: n == sel,
                onPressed: () async {
                  final a = await pickTv<String>(context, title: n, options: [('use', '使用此字体', null), ('delete', '删除', null)]);
                  if (a == 'use') await widget.app.settings.set('sub.font', n);
                  if (a == 'delete') {
                    await f.delete(n);
                    _r();
                  }
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _FontRow extends StatelessWidget {
  const _FontRow({required this.name, required this.selected, required this.onPressed, this.autofocus = false});
  final String name;
  final bool selected, autofocus;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return TvFocusable(
      autofocus: autofocus,
      scale: 1.02,
      onPressed: onPressed,
      builder: (c, f) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: f ? p.surfaceRaised : p.surface,
          borderRadius: BorderRadius.circular(Tv.radius),
          border: Border.all(color: selected ? p.accent : p.stroke),
        ),
        child: Row(
          children: [
            Expanded(child: Text(name, style: context.type.bodyStrong)),
            if (selected) Icon(FluentIcons.check_mark, color: p.accent, size: 16),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ backup --
class BackupPage extends StatefulWidget {
  const BackupPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() f, String ok) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      widget.app.toast(ok);
    } catch (e) {
      widget.app.toast('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final w = widget.svc.webdav;
    final last = app.settings.blob<Map>('webdav.last');
    final configured = app.settings.s('webdav.url').isNotEmpty;
    return SettingsFrame(
      title: '备份与恢复',
      phonePurpose: 'webdav',
      child: ListView(
        children: [
          _card(
            context,
            children: [
              Text('WebDAV', style: context.type.subtitle),
              const SizedBox(height: 4),
              Text(configured ? app.settings.s('webdav.url') : '未配置，请在「设置 > WebDAV 备份」或用手机填写地址与账号', style: context.type.caption),
              if (last != null) Text('上次${last['op'] == 'backup' ? '备份' : '恢复'}：${last['at']}', style: context.type.caption),
              const SizedBox(height: 12),
              Row(
                children: [
                  TvButton(label: '测试连接', autofocus: true, onPressed: !configured || _busy ? null : () => _run(w.test, '连接成功')),
                  const SizedBox(width: 10),
                  TvButton(
                    label: '立即备份',
                    primary: true,
                    onPressed: !configured || _busy
                        ? null
                        : () => _run(() async {
                            await w.backup();
                            if (mounted) setState(() {});
                          }, '已备份'),
                  ),
                  const SizedBox(width: 10),
                  TvButton(
                    label: '从备份恢复',
                    onPressed: !configured || _busy
                        ? null
                        : () => _run(() async {
                            final p = await w.peek();
                            if (!mounted) return;
                            if (!await confirmTv(context, '从 WebDAV 恢复', '备份时间 ${p['exportedAt']}，包含 ${p['servers']} 个服务器、${p['settings']} 项设置。会覆盖电视上的同名项。', ok: '恢复')) return;
                            await w.restore();
                          }, '已恢复'),
                  ),
                ],
              ),
            ],
          ),
          _card(
            context,
            children: [
              Text('缓存', style: context.type.subtitle),
              const SizedBox(height: 4),
              Text('图片缓存、更新安装包、在线字幕和临时文件。', style: context.type.caption),
              const SizedBox(height: 12),
              TvButton(
                label: '清除缓存',
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        await DefaultCacheManager().emptyCache();
                        PaintingBinding.instance.imageCache.clear();
                        final tmp = await getTemporaryDirectory();
                        if (await tmp.exists()) {
                          for (final e in tmp.listSync()) {
                            try {
                              await e.delete(recursive: true);
                            } catch (_) {}
                          }
                        }
                        app.homeCache.clear();
                      }, '缓存已清除完毕'),
              ),
            ],
          ),
          _card(
            context,
            children: [
              Text('播放记忆', style: context.type.subtitle),
              const SizedBox(height: 4),
              Text('按剧集/电影记住的音轨、字幕、版本、弹幕匹配和片头片尾标记。', style: context.type.caption),
              const SizedBox(height: 12),
              TvButton(
                label: '清除全部记忆',
                danger: true,
                onPressed: () async {
                  if (!await confirmTv(context, '清除播放记忆', '确定清除所有记忆？', ok: '清除', danger: true)) return;
                  final n = await app.memory.clear();
                  app.toast('已清除 $n 条记忆');
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ trakt --
class TraktPage extends StatefulWidget {
  const TraktPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<TraktPage> createState() => _TraktPageState();
}

class _TraktPageState extends State<TraktPage> {
  Map<String, dynamic>? _code;
  bool _cancel = false;
  String? _err;

  @override
  void dispose() {
    _cancel = true;
    super.dispose();
  }

  Future<void> _start() async {
    final t = widget.svc.trakt;
    setState(() => (_err = null, _code = null));
    try {
      final c = await t.startDeviceAuth();
      if (!mounted) return;
      setState(() => _code = c);
      _cancel = false;
      final ok = await t.pollDeviceToken('${c['device_code']}', intervalSec: (c['interval'] as num?)?.toInt() ?? 5, expiresIn: (c['expires_in'] as num?)?.toInt() ?? 600, cancelled: () => _cancel);
      if (!mounted) return;
      setState(() => _code = null);
      if (ok) {
        await widget.app.settings.set('trakt.enabled', true);
        widget.app.toast('Trakt 授权成功');
      } else {
        setState(() => _err = '授权未完成或已过期');
      }
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.svc.trakt;
    final authorized = t.accessToken != null;
    final url = _code == null ? null : '${_code!['verification_url']}';
    return SettingsFrame(
      title: 'Trakt 授权',
      phonePurpose: 'trakt',
      child: ListView(
        children: [
          _card(
            context,
            children: [
              Text(authorized ? '已授权${t.username == null ? '' : '：${t.username}'}' : '未授权', style: context.type.subtitle),
              const SizedBox(height: 4),
              Text('需要先在 trakt.tv/oauth/applications 创建应用，并在「设置 > Trakt 同步」（或手机上）填写 Client ID 与 Client Secret。', style: context.type.caption),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (!authorized) TvButton(label: '开始授权', primary: true, autofocus: true, onPressed: _code == null ? _start : null),
                  if (authorized)
                    TvButton(
                      label: '退出授权',
                      autofocus: true,
                      onPressed: () async {
                        await t.logout();
                        if (mounted) setState(() {});
                      },
                    ),
                  const SizedBox(width: 10),
                  TvButton(label: 'Trakt 设置', onPressed: () => context.push('/settings/s/trakt')),
                ],
              ),
              if (_err != null)
                PadTop(
                  8,
                  child: Text(_err!, style: context.type.caption?.copyWith(color: Palette.danger)),
                ),
            ],
          ),
          if (_code != null)
            _card(
              context,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    qrBox(url!, size: 170),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('用手机扫码打开 $url', style: context.type.body),
                          const SizedBox(height: 12),
                          Text('输入代码', style: context.type.caption),
                          SelectableText('${_code!['user_code']}', style: context.type.display?.copyWith(letterSpacing: 6, color: context.pal.accent)),
                          const SizedBox(height: 12),
                          Text('授权后此页会自动完成', style: context.type.caption),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ about --
class AboutPage extends StatefulWidget {
  const AboutPage({required this.app, required this.svc, super.key});
  final AppState app;
  final Services svc;
  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  bool _checking = false;

  @override
  Widget build(BuildContext context) {
    final u = widget.svc.update;
    return SettingsFrame(
      title: '关于与更新',
      phonePurpose: null,
      child: ValueListenableBuilder(
        valueListenable: u.progress,
        builder: (context, prog, _) => ListView(
          children: [
            _card(
              context,
              children: [
                Text('柴柴TV ${widget.app.appVersion}', style: context.type.subtitle),
                const SizedBox(height: 4),
                Text('Emby / Jellyfin 的 Android TV 客户端。弹幕、mihomo 节点（仅本应用）、手机扫码配置、Trakt、WebDAV、DLNA。', style: context.type.caption),
                Text('更新源：github.com/${widget.app.settings.s('update.repo')}', style: context.type.caption),
                const SizedBox(height: 12),
                Row(
                  children: [
                    TvButton(
                      label: _checking ? '检查中…' : '检查更新',
                      autofocus: true,
                      onPressed: _checking || prog != null
                          ? null
                          : () async {
                              setState(() => _checking = true);
                              try {
                                final r = await u.check();
                                if (r == null) widget.app.toast('已是最新版本');
                              } catch (e) {
                                widget.app.toast('$e', error: true);
                              } finally {
                                if (mounted) setState(() => _checking = false);
                              }
                            },
                    ),
                    const SizedBox(width: 10),
                    TvButton(label: '更新设置', onPressed: () => context.push('/settings/s/about')),
                  ],
                ),
              ],
            ),
            ValueListenableBuilder(
              valueListenable: u.available,
              builder: (context, info, _) => info == null
                  ? const SizedBox.shrink()
                  : _card(
                      context,
                      children: [
                        Text('新版本 ${info.version}', style: context.type.subtitle),
                        const SizedBox(height: 6),
                        Text(info.notes.isEmpty ? '（无更新说明）' : info.notes, maxLines: 10, overflow: TextOverflow.ellipsis, style: context.type.caption),
                        const SizedBox(height: 12),
                        if (prog != null) PadBottom(10, child: ProgressBar(value: prog * 100)),
                        Row(
                          children: [
                            if (prog == null)
                              TvButton(
                                label: info.apkUrl == null ? '无适用安装包' : '下载并安装${info.size > 0 ? '（${formatBytes(info.size)}）' : ''}',
                                primary: true,
                                onPressed: info.apkUrl == null ? null : () => u.downloadAndInstall(info).catchError((e) => widget.app.toast('$e', error: true)),
                              )
                            else
                              TvButton(label: '取消下载', onPressed: u.cancel),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
