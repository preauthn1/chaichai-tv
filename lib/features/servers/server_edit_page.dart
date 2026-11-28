import 'package:android_tv_text_field/native_textfield_tv.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:pad/pad.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/redaction.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/emby/server_config.dart';

/// Add / edit a server: address, credentials, options, backup routes.
/// Typing on TV is the fallback; the "用手机填写" button opens the phone console.
class ServerEditPage extends StatefulWidget {
  const ServerEditPage({required this.app, required this.svc, this.serverId, super.key});
  final AppState app;
  final Services svc;
  final String? serverId;
  @override
  State<ServerEditPage> createState() => _ServerEditPageState();
}

class _ServerEditPageState extends State<ServerEditPage> {
  late final ServerConfig? _orig = widget.serverId == null ? null : widget.app.servers.byId(widget.serverId!);
  final _alias = NativeTextFieldController();
  final _addr = NativeTextFieldController();
  final _port = NativeTextFieldController();
  final _path = NativeTextFieldController();
  final _user = NativeTextFieldController();
  final _pass = NativeTextFieldController();
  final _note = NativeTextFieldController();
  final _icon = NativeTextFieldController();
  String _protocol = 'http';
  bool _trustAll = false, _directOnly = false, _strm = false, _busy = false;
  List<BackupRoute> _routes = [];
  String? _error;

  bool get _native => widget.app.settings.s('input.mode') == 'native';

  @override
  void initState() {
    super.initState();
    final s = _orig;
    if (s != null) {
      _alias.text = s.alias;
      _addr.text = s.host;
      _port.text = '${s.port}';
      _path.text = s.path;
      _user.text = s.username;
      _pass.text = s.password;
      _note.text = s.note ?? '';
      _icon.text = s.iconUrl ?? '';
      _protocol = s.protocol;
      _trustAll = s.trustAllCerts;
      _directOnly = s.directOnly;
      _strm = s.enableStrmDirectPlay;
      _routes = List.of(s.backupRoutes);
    } else {
      _port.text = '8096';
    }
  }

  @override
  void dispose() {
    for (final c in [_alias, _addr, _port, _path, _user, _pass, _note, _icon]) {
      c.dispose();
    }
    super.dispose();
  }

  ServerConfig _build() {
    final e = Endpoint.normalize(_protocol, _addr.text, int.tryParse(_port.text.trim()) ?? 8096, _path.text);
    final base = _orig ?? ServerConfig(alias: '', protocol: e.protocol, host: e.host, port: e.port);
    return base.copyWith(
      alias: _alias.text.trim(),
      protocol: e.protocol,
      host: e.host,
      port: e.port,
      path: e.path,
      username: _user.text.trim(),
      password: _pass.text,
      note: _note.text.trim(),
      iconUrl: _icon.text.trim().isEmpty ? null : _icon.text.trim(),
      trustAllCerts: _trustAll,
      directOnly: _directOnly,
      enableStrmDirectPlay: _strm,
      backupRoutes: _routes,
      activeBackupRouteId: _routes.any((r) => r.id == base.activeBackupRouteId) ? base.activeBackupRouteId : null,
      clearSession: _orig != null && (_orig.primaryEndpoint.display != e.display || _orig.username != _user.text.trim() || _orig.password != _pass.text),
    );
  }

  Future<void> _save() async {
    final s = _build();
    if (s.host.isEmpty) return setState(() => _error = '请填写服务器地址');
    if (s.username.isEmpty) return setState(() => _error = '请填写用户名');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final next = await widget.app.login(s);
      if (!mounted) return;
      await widget.app.switchServer(next.id);
      if (mounted) context.go('/home');
    } catch (e) {
      if (mounted) setState(() => _error = redactCredentials('验证失败：$e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveOnly() async {
    final s = _build();
    if (s.host.isEmpty) return setState(() => _error = '请填写服务器地址');
    await widget.app.servers.upsert(s);
    if (mounted) context.pop();
  }

  Future<void> _addRoute([BackupRoute? edit]) async {
    final alias = NativeTextFieldController(text: edit?.alias ?? '');
    final addr = NativeTextFieldController(text: edit == null ? '' : edit.endpoint.display);
    var direct = edit?.directOnly ?? false;
    final ok = await showTvDialog<bool>(
      context,
      title: edit == null ? '新增线路' : '编辑线路',
      content: StatefulBuilder(
        builder: (c, set) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TvField(label: '线路名称', controller: alias, nativeInput: _native, placeholder: '例如：走专线、外网'),
            const SizedBox(height: 12),
            TvField(label: '地址', controller: addr, nativeInput: _native, placeholder: 'https://emby.example.com:443/emby', keyboardType: TextInputType.url),
            const SizedBox(height: 12),
            ToggleSwitch(checked: direct, onChanged: (v) => set(() => direct = v), content: const Text('仅直连（不使用代理）')),
          ],
        ),
      ),
      actions: (c) => [TvButton(label: '保存', primary: true, onPressed: () => Navigator.of(c).pop(true)), TvButton(label: '取消', onPressed: () => Navigator.of(c).pop(false))],
    );
    if (ok == true && addr.text.trim().isNotEmpty) {
      final e = Endpoint.normalize(_protocol, addr.text, int.tryParse(_port.text) ?? 8096, '');
      final r = BackupRoute(id: edit?.id, alias: alias.text.trim().isEmpty ? '备用线路' : alias.text.trim(), protocol: e.protocol, host: e.host, port: e.port, path: e.path, directOnly: direct);
      setState(() {
        final i = _routes.indexWhere((x) => x.id == r.id);
        i < 0 ? _routes.add(r) : _routes[i] = r;
      });
    }
    alias.dispose();
    addr.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    Widget toggle(String label, bool v, ValueChanged<bool> on, [String? help]) => PadBottom(
      10,
      child: TvFocusable(
        scale: 1.01,
        onPressed: () => on(!v),
        builder: (c, f) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: f ? p.surfaceRaised : p.surface, borderRadius: BorderRadius.circular(Tv.radius)),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: context.type.bodyStrong),
                    if (help != null) Text(help, style: context.type.caption),
                  ],
                ),
              ),
              IgnorePointer(
                child: ToggleSwitch(checked: v, onChanged: (_) {}),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(_orig == null ? '添加服务器' : '编辑服务器', style: context.type.titleLarge),
              const Spacer(),
              TvButton(label: '用手机填写', icon: FluentIcons.q_r_code, onPressed: () => context.push('/phone?purpose=server${_orig == null ? '' : '&id=${_orig.id}'}')),
            ],
          ),
          const SizedBox(height: Tv.gap),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 40),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('协议', style: context.type.bodyStrong),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              for (final pr in ['http', 'https'])
                                PadRight(
                                  10,
                                  child: TvButton(
                                    label: pr.toUpperCase(),
                                    primary: _protocol == pr,
                                    onPressed: () => setState(() {
                                      _protocol = pr;
                                      if (_port.text == '8096' && pr == 'https') _port.text = '443';
                                      if (_port.text == '443' && pr == 'http') _port.text = '8096';
                                    }),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TvField(
                            label: '服务器地址',
                            controller: _addr,
                            nativeInput: _native,
                            placeholder: '192.168.1.10 或 https://emby.example.com',
                            keyboardType: TextInputType.url,
                            autofocus: _orig == null,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TvField(label: '端口', controller: _port, nativeInput: _native, keyboardType: TextInputType.number),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                flex: 2,
                                child: TvField(label: '路径（可选）', controller: _path, nativeInput: _native, placeholder: '常用于反向代理，如 /emby'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TvField(label: '用户名', controller: _user, nativeInput: _native),
                          const SizedBox(height: 12),
                          TvField(label: '密码', controller: _pass, nativeInput: _native, secret: true),
                        ],
                      ),
                    ),
                    const SizedBox(width: Tv.gapLarge),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TvField(label: '名称（可选）', controller: _alias, nativeInput: _native, placeholder: '例如：家里主服、走专线、朋友共享'),
                          const SizedBox(height: 12),
                          TvField(label: '备注（可选）', controller: _note, nativeInput: _native),
                          const SizedBox(height: 12),
                          TvField(label: '图标地址（可选）', controller: _icon, nativeInput: _native, placeholder: 'https://.../icon.png', keyboardType: TextInputType.url),
                          const SizedBox(height: 16),
                          toggle('信任所有 SSL 证书（不安全）', _trustAll, (v) => setState(() => _trustAll = v), '仅用于自签名证书，会降低安全性'),
                          toggle('仅直连（不使用代理）', _directOnly, (v) => setState(() => _directOnly = v)),
                          toggle('STRM 直链播放', _strm, (v) => setState(() => _strm = v), '开启后此服务器的 STRM 文件优先尝试直链播放，不清楚请不要开启'),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Tv.gap),
                Row(
                  children: [
                    Text('备用线路', style: context.type.subtitle),
                    const SizedBox(width: 12),
                    TvButton(label: '新增线路', icon: FluentIcons.add, compact: true, onPressed: () => _addRoute()),
                  ],
                ),
                const SizedBox(height: 8),
                for (final r in _routes)
                  PadBottom(
                    8,
                    child: Row(
                      children: [
                        Expanded(child: Text('${r.alias}  ${r.endpoint.display}${r.directOnly ? '  仅直连' : ''}', style: context.type.body)),
                        TvButton(label: '编辑', compact: true, onPressed: () => _addRoute(r)),
                        const SizedBox(width: 8),
                        TvButton(label: '删除', compact: true, danger: true, onPressed: () => setState(() => _routes.remove(r))),
                      ],
                    ),
                  ),
                if (_routes.isEmpty) Text('主线路不可用时可以切换到备用线路', style: context.type.caption),
                const SizedBox(height: Tv.gap),
                if (_error != null)
                  PadBottom(
                    10,
                    child: Text(_error!, style: context.type.body?.copyWith(color: Palette.danger)),
                  ),
                Row(
                  children: [
                    TvButton(label: _busy ? '正在验证连接，请稍候…' : '保存并登录', icon: FluentIcons.save, primary: true, onPressed: _busy ? null : _save),
                    const SizedBox(width: 12),
                    TvButton(label: '仅保存', onPressed: _busy ? null : _saveOnly),
                    const SizedBox(width: 12),
                    TvButton(label: '取消', onPressed: () => context.pop()),
                  ],
                ),
                PadTop(8, child: Text('点击保存将验证服务器连接并保存配置', style: context.type.caption)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
