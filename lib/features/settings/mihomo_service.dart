import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';

import 'package:dio/dio.dart' as d;
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../app/app_state.dart';
import '../../app/redaction.dart';
import '../../data/emby/emby_client.dart';

const mihomoVersion = 'v1.19.34';
const _channel = MethodChannel('io.chaichai.tv/mihomo');

/// App-scoped mihomo: the official core runs as a child process of this app with a
/// loopback-only, password-protected mixed listener. Only this app's HTTP clients
/// (dio, mpv) are pointed at it. No VpnService, no system proxy, allow-lan off,
/// TUN off, no DNS listener; the native side rewrites every inbound field of any
/// user YAML before validation (`mihomo -t`) and launch.
class MihomoService extends ChangeNotifier implements MihomoHook {
  MihomoService(this.app);
  final AppState app;

  bool running = false;
  String? coreVersion, error, abi;
  int? _mixedPort;
  String? _controllerPath;
  String? _secret, _proxyUser, _proxyPass;

  @override
  int? get httpPort => running && _ready ? _mixedPort : null;
  bool _ready = false;
  @override
  String? get proxyUser => _proxyUser;
  @override
  String? get proxyPass => _proxyPass;

  String get subscription => app.settings.privateValue('mihomo.sub') ?? '';
  String get customYaml => app.settings.privateValue('mihomo.yaml') ?? '';
  String get source => app.settings.prefs.getString('mihomo.source') ?? (customYaml.isNotEmpty ? 'yaml' : 'sub');

  static final _rng = Random.secure();
  static String _rand(int n) => base64Url.encode(List.generate(n, (_) => _rng.nextInt(256))).replaceAll(RegExp(r'[=\-_]'), 'x');

  bool get _wanted {
    final m = app.settings.s('net.mode');
    return m == 'mihomo' || (m == 'proxy' && app.settings.s('proxy.protocol') == 'socks5');
  }

  /// Called at startup and whenever network settings change.
  Future<void> restore() async {
    _lastKey = _networkKey;
    app.settings.addListener(_onSettings);
    if (_wanted) await start().catchError((_) {});
  }

  String _lastKey = '';
  String get _networkKey =>
      '${app.settings.s('net.mode')}|${app.settings.s('proxy.protocol')}|${app.settings.s('proxy.host')}|${app.settings.i('proxy.port')}|${app.settings.s('proxy.username')}|${app.settings.s('proxy.password')}|${app.settings.s('mihomo.mode')}|${app.settings.b('proxy.bypassLan')}';
  void _onSettings() {
    final key = _networkKey;
    if (key == _lastKey) return;
    _lastKey = key;
    if (_wanted) {
      unawaited(start().catchError((_) {}));
    } else {
      unawaited(stop());
    }
  }

  @override
  Future<void> ensureRunning() async {
    if (!running) await start();
  }

  Map<String, dynamic> describe() => {
    'version': mihomoVersion,
    'coreVersion': coreVersion,
    'abi': abi,
    'running': running,
    'error': error,
    'source': source,
    'subscriptionSet': subscription.isNotEmpty,
    'subscriptionHost': Uri.tryParse(subscription)?.host,
    'yamlSet': customYaml.isNotEmpty,
    'mode': app.settings.s('mihomo.mode'),
    'netMode': app.settings.s('net.mode'),
    'boundary': running ? {'listener': '127.0.0.1:$_mixedPort（仅本应用，带密码）', 'controller': '应用私有套接字', 'tun': false, 'allowLan': false, 'systemProxy': false} : null,
  };

  /// Generated config for subscription / socks5-bridge mode. The native side still
  /// enforces the inbound boundary on top of this.
  String _generated() {
    final s = app.settings;
    final buf = StringBuffer()
      ..writeln('mode: ${s.s('mihomo.mode')}')
      ..writeln('log-level: warning')
      ..writeln('ipv6: false')
      ..writeln('geo-auto-update: false');
    if (s.s('net.mode') == 'proxy' && s.s('proxy.protocol') == 'socks5') {
      buf
        ..writeln('proxies:')
        ..writeln('  - name: 上游SOCKS5')
        ..writeln('    type: socks5')
        ..writeln('    server: ${jsonEncode(s.s('proxy.host'))}')
        ..writeln('    port: ${s.i('proxy.port')}');
      if (s.s('proxy.username').isNotEmpty) {
        buf
          ..writeln('    username: ${jsonEncode(s.s('proxy.username'))}')
          ..writeln('    password: ${jsonEncode(s.s('proxy.password'))}');
      }
      buf
        ..writeln('proxy-groups:')
        ..writeln('  - {name: 节点选择, type: select, proxies: [上游SOCKS5, DIRECT]}');
    } else {
      if (subscription.isEmpty) throw StateError('请先在手机控制页填写订阅地址或粘贴配置');
      buf
        ..writeln('proxy-providers:')
        ..writeln('  订阅:')
        ..writeln('    type: http')
        ..writeln('    url: ${jsonEncode(subscription)}')
        ..writeln('    interval: 86400')
        // Pull the subscription directly: through its own (still empty) group it would fail.
        ..writeln('    proxy: DIRECT')
        ..writeln('    header: {User-Agent: ["clash.meta/$mihomoVersion"]}')
        ..writeln('    path: ./providers/sub.yaml')
        ..writeln('    health-check: {enable: true, url: "https://www.gstatic.com/generate_204", interval: 600}')
        ..writeln('proxy-groups:')
        ..writeln('  - {name: 节点选择, type: select, use: [订阅], proxies: [自动选择, DIRECT]}')
        ..writeln('  - {name: 自动选择, type: url-test, use: [订阅], url: "https://www.gstatic.com/generate_204", interval: 300, tolerance: 50}');
    }
    buf
      ..writeln('rules:')
      ..writeln('  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve');
    if (s.b('proxy.bypassLan')) {
      buf
        ..writeln('  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve')
        ..writeln('  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve')
        ..writeln('  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve')
        ..writeln('  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve');
    }
    buf.writeln('  - MATCH,节点选择');
    return buf.toString();
  }

  Future<void> _pending = Future.value();

  Future<void> _enqueue(Future<void> Function() op) {
    final next = _pending.then((_) => op());
    _pending = next.catchError((_) {});
    return next;
  }

  Future<void> start() => _enqueue(_start);

  Future<void> _start() async {
    running = false;
    _ready = false;
    error = null;
    try {
      final yaml = source == 'yaml' && customYaml.isNotEmpty && !(app.settings.s('net.mode') == 'proxy' && app.settings.s('proxy.protocol') == 'socks5') ? customYaml : _generated();
      _secret = _rand(18);
      _proxyUser = 'cc${_rand(6)}';
      _proxyPass = _rand(18);
      final r = await _channel.invokeMapMethod<String, dynamic>('start', {'yaml': yaml, 'secret': _secret, 'proxyUser': _proxyUser, 'proxyPass': _proxyPass});
      running = r?['running'] == true;
      _mixedPort = (r?['mixedPort'] as num?)?.toInt();
      _controllerPath = r?['controllerPath'] as String?;
      coreVersion = r?['version'] as String?;
      abi = r?['abi'] as String?;
      if (!running) error = '核心启动失败，请检查配置';
      // Wait for the controller to answer before routing traffic through it.
      if (running) {
        var ready = false;
        for (var i = 0; i < 30; i++) {
          try {
            await _ctl('GET', '/version');
            ready = true;
            break;
          } catch (_) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
        }
        if (!ready) {
          await _stop();
          throw StateError('无法连接 mihomo 控制接口');
        }
        _ready = true;
        // http providers load in the background; give the first pull a moment so the
        // node list is populated when the page re-reads.
        for (var i = 0; i < 20; i++) {
          try {
            final pv = await _ctl('GET', '/providers/proxies') as Map;
            final ok = ((pv['providers'] as Map?) ?? const {}).values.whereType<Map>().where((m) => m['vehicleType'] != 'Compatible').every((m) => ((m['proxies'] as List?) ?? const []).isNotEmpty);
            if (ok) break;
          } catch (_) {}
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    } on PlatformException catch (e) {
      running = false;
      error = redactCredentials(e.message ?? '核心启动失败');
    } catch (e) {
      running = false;
      error = redactCredentials('$e');
    }
    notifyListeners();
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.notifyListeners();
  }

  Future<void> shutdown() async {
    app.settings.removeListener(_onSettings);
    await _pending;
    if (running) await stop();
    dispose();
  }

  Future<void> stop() => _enqueue(_stop);

  Future<void> _stop() async {
    try {
      await _channel.invokeMethod('stop');
    } catch (_) {}
    running = false;
    notifyListeners();
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.notifyListeners();
  }

  Future<void> setSubscription(String url) async {
    if (url.isNotEmpty) {
      final u = Uri.tryParse(url);
      if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) throw const FormatException('订阅地址必须是 http/https');
    }
    await app.settings.setPrivateValue('mihomo.sub', url);
    await app.settings.prefs.setString('mihomo.source', 'sub');
    if (running || app.settings.s('net.mode') == 'mihomo') await start();
  }

  /// Validates (and optionally activates) a full user YAML. Inbound fields are always
  /// rewritten natively to the app-only boundary.
  Future<Map<String, dynamic>> applyConfig(String yaml, {required bool activate}) async {
    if (yaml.trim().isEmpty) throw const FormatException('配置为空');
    if (yaml.length > 1024 * 1024) throw const FormatException('配置超过 1 MiB');
    final r = await _channel.invokeMapMethod<String, dynamic>('validate', {'yaml': yaml});
    final ok = r?['ok'] == true;
    if (ok && activate) {
      await app.settings.setPrivateValue('mihomo.yaml', yaml);
      await app.settings.prefs.setString('mihomo.source', 'yaml');
      await start();
    }
    return {'ok': ok, 'output': ok ? '校验通过' : '配置未通过核心校验', 'activated': ok && activate && running, ...describe()};
  }

  Future<void> updateSubscription() async {
    final p = await _ctl('GET', '/providers/proxies') as Map?;
    final names = ((p?['providers'] as Map?) ?? const {}).keys.where((k) => k != 'default');
    for (final n in names) {
      await _ctl('PUT', '/providers/proxies/${Uri.encodeComponent('$n')}', timeout: const Duration(seconds: 40));
    }
  }

  Future<dynamic> _ctl(String method, String path, {Object? body, Duration timeout = const Duration(seconds: 8)}) async {
    final pathToSocket = _controllerPath;
    if (!running || pathToSocket == null) throw StateError('mihomo 未运行');
    final dio = d.Dio(d.BaseOptions(baseUrl: 'http://localhost', connectTimeout: const Duration(seconds: 3), receiveTimeout: timeout, validateStatus: (_) => true));
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (_, _, _) => Socket.startConnect(InternetAddress(pathToSocket, type: InternetAddressType.unix), 0),
    );
    try {
      final r = await dio.request(
        path,
        data: body,
        options: d.Options(method: method, headers: {'Authorization': 'Bearer $_secret'}),
      );
      final s = r.statusCode ?? 0;
      if ((s == 503 || s == 504) && path.contains('/delay?')) return {};
      if (s >= 400) throw Exception('mihomo 返回 $s');
      return r.data;
    } finally {
      dio.close(force: true);
    }
  }

  /// Groups, nodes and subscription status for TV / phone UI.
  Future<Map<String, dynamic>> proxies() async {
    final v = await _ctl('GET', '/proxies') as Map;
    final all = ((v['proxies'] as Map?) ?? const {}).cast<String, dynamic>();
    const builtin = {'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'PASS-RULE', 'COMPATIBLE', 'GLOBAL'};
    int? delayOf(String n) {
      final h = (all[n] as Map?)?['history'] as List?;
      return h == null || h.isEmpty ? null : ((h.last as Map)['delay'] as num?)?.toInt();
    }

    final groups = <Map<String, dynamic>>[];
    for (final e in all.entries) {
      final p = (e.value as Map).cast<String, dynamic>();
      final type = '${p['type']}';
      if (!['Selector', 'URLTest', 'Fallback', 'LoadBalance'].contains(type) || e.key == 'GLOBAL') continue;
      final members = [for (final n in (p['all'] as List? ?? const [])) '$n'];
      groups.add({
        'name': e.key,
        'type': type,
        'now': p['now'] == 'COMPATIBLE' ? null : p['now'],
        'selectable': type == 'Selector',
        // COMPATIBLE is mihomo's placeholder for a group that has no usable member.
        'empty': members.every((n) => n == 'COMPATIBLE'),
        'all': [
          for (final n in members)
            if (n != 'COMPATIBLE') {'name': n, 'type': (all[n] as Map?)?['type'], 'delay': delayOf(n)},
        ],
      });
    }
    // Plain nodes (not groups, not builtins), so the user always sees what was loaded.
    final nodes = [
      for (final e in all.entries)
        if (!builtin.contains(e.key) && !['Selector', 'URLTest', 'Fallback', 'LoadBalance'].contains('${(e.value as Map)['type']}'))
          {'name': e.key, 'type': (e.value as Map)['type'], 'delay': delayOf(e.key)},
    ];
    final providers = <Map<String, dynamic>>[];
    try {
      final pv = await _ctl('GET', '/providers/proxies') as Map;
      for (final e in ((pv['providers'] as Map?) ?? const {}).entries) {
        final m = (e.value as Map).cast<String, dynamic>();
        if (m['vehicleType'] == 'Compatible') continue;
        providers.add({'name': e.key, 'vehicle': m['vehicleType'], 'count': (m['proxies'] as List?)?.length ?? 0, 'updatedAt': m['updatedAt']});
      }
    } catch (_) {}
    String? hint;
    if (nodes.isEmpty) {
      hint = '尚无可用节点，请检查订阅地址及网络后更新订阅';
    }
    return {'groups': groups, 'nodes': nodes, 'providers': providers, 'hint': hint, ...describe()};
  }

  Future<void> select(String group, String name) async {
    if (name.isEmpty) throw const FormatException('节点名为空');
    await _ctl('PUT', '/proxies/${Uri.encodeComponent(group)}', body: {'name': name});
    // Drop live connections so the new node takes effect for open streams.
    await _ctl('DELETE', '/connections').catchError((_) => null);
  }

  Future<Map<String, dynamic>> groupDelay(String group) async {
    final v = await _ctl(
      'GET',
      '/group/${Uri.encodeComponent(group)}/delay?url=${Uri.encodeQueryComponent('https://www.gstatic.com/generate_204')}&timeout=5000',
      timeout: const Duration(seconds: 15),
    );
    return {'delays': v is Map ? v : {}};
  }

  Future<Map<String, dynamic>> proxyDelay(String name) async {
    final v = await _ctl(
      'GET',
      '/proxies/${Uri.encodeComponent(name)}/delay?url=${Uri.encodeQueryComponent('https://www.gstatic.com/generate_204')}&timeout=5000',
      timeout: const Duration(seconds: 10),
    );
    return {'delay': v is Map ? (v['delay'] ?? 0) : 0};
  }

  /// Proxy URL including credentials for clients that need it inline (mpv).
  String? get proxyUrl => httpPort == null ? null : 'http://$_proxyUser:$_proxyPass@127.0.0.1:$httpPort';
}

extension MihomoProxy on MihomoService {
  OutboundProxy? get outbound => httpPort == null ? null : OutboundProxy(scheme: 'http', host: '127.0.0.1', port: httpPort!, username: proxyUser, password: proxyPass);
}
