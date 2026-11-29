import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../settings/tools_pages.dart' show qrBox;
import 'console_server.dart';

const _purposeText = {
  'server': '在手机上填写服务器地址和账号，保存后电视自动登录。',
  'search': '在手机上输入片名，电视会直接搜索。',
  'danmaku': '在手机上输入剧名，电视会显示弹幕搜索结果。',
  'mihomo': '在手机上填写订阅地址、粘贴配置或切换节点。',
  'fonts': '在手机上选择字体文件上传到电视。',
  'webdav': '在手机上填写 WebDAV 地址与账号，或直接备份、恢复。',
  'trakt': '在手机上填写 Trakt Client ID 与 Secret。',
  'icons': '在手机上粘贴图标库 JSON 地址（每行一个），保存后电视的「更换图标」会立即出现。',
  'settings': '在手机上可以修改全部设置、服务器、弹幕源和节点。',
};

/// Phone control ("扫码配置"): starts the console server if needed and shows a
/// single-use pairing QR. Scanning it opens the console on the phone.
class PhonePage extends StatefulWidget {
  const PhonePage({required this.app, required this.svc, this.purpose, super.key});
  final AppState app;
  final Services svc;
  final String? purpose;
  @override
  State<PhonePage> createState() => _PhonePageState();
}

class _PhonePageState extends State<PhonePage> {
  bool _starting = true;
  int _sessionsAtOpen = 0;
  StreamSubscription<String>? _search;

  ConsoleServer get _c => widget.svc.console;

  @override
  void initState() {
    super.initState();
    _c.changes.addListener(_r);
    _c.purpose = widget.purpose;
    unawaited(_boot());
    // A search typed on the phone while this page is open should land on the search tab.
    if (widget.purpose == 'search' || widget.purpose == 'danmaku') {
      _search = (widget.purpose == 'search' ? _c.searchInput : _c.danmakuSearchInput).listen((q) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) context.pop(q);
      });
    }
  }

  Future<void> _boot() async {
    if (!_c.running) await _c.start();
    if (!mounted) return;
    _c.refreshPairCode();
    _sessionsAtOpen = _c.sessionCount.value;
    if (mounted) setState(() => _starting = false);
  }

  @override
  void dispose() {
    _search?.cancel();
    _c.changes.removeListener(_r);
    if (_c.purpose == widget.purpose) _c.purpose = null;
    super.dispose();
  }

  void _r() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = widget.svc.console;
    final url = c.pairingUrl;
    final sessions = c.sessionCount.value;
    final idle = widget.app.settings.i('console.idleMinutes');
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, Tv.safeV),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 300,
            child: Center(
              child: _starting
                  ? const ProgressRing()
                  : url == null
                  ? Text(
                      c.error ?? '手机控制未启动',
                      textAlign: TextAlign.center,
                      style: context.type.body?.copyWith(color: Palette.danger),
                    )
                  : qrBox(url, size: 250),
            ),
          ),
          const SizedBox(width: 40),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('用手机扫码', style: context.type.titleLarge),
                const SizedBox(height: 10),
                Text(_purposeText[widget.purpose] ?? _purposeText['settings']!, style: context.type.bodyLarge),
                const SizedBox(height: 18),
                Text('1. 手机和电视连接同一个 Wi-Fi / 局域网', style: context.type.body),
                Text('2. 用相机或浏览器扫描左侧二维码', style: context.type.body),
                Text('3. 每个二维码只能配对一次，用过后会自动刷新', style: context.type.body),
                const SizedBox(height: 14),
                if (c.displayUrl != null) Text('地址：${c.displayUrl}', style: context.type.caption),
                Text('明文 HTTP，只应在可信局域网使用；空闲 $idle 分钟后自动关闭。', style: context.type.caption),
                const SizedBox(height: 8),
                Text(
                  sessions > _sessionsAtOpen ? '手机已连接，可以在手机上操作了' : (sessions > 0 ? '已连接 $sessions 台手机' : '等待手机连接…'),
                  style: context.type.bodyStrong?.copyWith(color: sessions > 0 ? Palette.success : p.textSecondary),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    TvButton(label: '完成', primary: true, autofocus: true, onPressed: () => context.canPop() ? context.pop() : context.go('/servers')),
                    TvButton(label: '刷新二维码', icon: FluentIcons.refresh, onPressed: c.running ? c.refreshPairCode : null),
                    if (sessions > 0)
                      TvButton(
                        label: '断开所有手机',
                        onPressed: () {
                          c.revokeAll();
                          widget.app.toast('已断开所有手机');
                        },
                      ),
                    if (!c.running) TvButton(label: '重新启动', onPressed: () => c.start()),
                    if (c.running)
                      TvButton(
                        label: '关闭手机控制',
                        danger: true,
                        onPressed: () async {
                          await c.stop();
                          if (context.mounted) context.canPop() ? context.pop() : context.go('/servers');
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
