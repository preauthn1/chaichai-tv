import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';

import 'package:crypto/crypto.dart';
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
        // Cache per subscription URL: mihomo trusts a fresh cache file and skips the pull,
        // so a shared path would keep showing the previous subscription's nodes.
        ..writeln('    path: ./providers/sub-${sha1.convert(utf8.encode(subscription)).toString().substring(0, 12)}.yaml')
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
        providerError = null;
        // Still empty after the first pull: ask once more to learn why (mihomo only logs it).
        try {
          final pv = await _ctl('GET', '/providers/proxies') as Map;
          final empty = ((pv['providers'] as Map?) ?? const {}).entries.any(
            (e) => e.value is Map && (e.value as Map)['vehicleType'] != 'Compatible' && (((e.value as Map)['proxies'] as List?) ?? const []).isEmpty,
          );
          if (empty) await updateSubscription();
        } catch (_) {}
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

  /// Last provider pull failure (already redacted), shown when no node is loaded.
  String? providerError;

  /// Re-pulls every subscription provider. mihomo answers 503 with the fetch error when a
  /// pull fails; each provider is tried independently and failures are reported together.
  Future<void> updateSubscription() async {
    final p = await _ctl('GET', '/providers/proxies') as Map?;
    final names = [
      for (final e in ((p?['providers'] as Map?) ?? const {}).entries)
        if (e.value is Map && (e.value as Map)['vehicleType'] != 'Compatible') '${e.key}',
    ];
    if (names.isEmpty) throw const MihomoException('当前配置没有订阅（proxy-providers），无需更新');
    final failed = <String>[];
    for (final n in names) {
      try {
        await _ctl('PUT', '/providers/proxies/${Uri.encodeComponent(n)}', timeout: const Duration(seconds: 40));
      } on MihomoException catch (e) {
        failed.add(names.length == 1 ? e.message : '「$n」${e.message}');
      }
    }
    providerError = failed.isEmpty ? null : failed.join('；');
    notifyListeners();
    if (failed.isNotEmpty) throw MihomoException('订阅更新失败：$providerError');
  }

  /// Human-readable controller error. Subscription URLs carry account tokens, so any URL
  /// in mihomo's message is reduced to scheme://host.
  static String describeControllerError(int status, Object? data) {
    var msg = data is Map ? '${data['message'] ?? ''}' : (data is String ? data : '');
    msg = msg.replaceAllMapped(RegExp(r'(https?://)([^/\s"?#]+)[^\s"]*'), (m) => '${m[1]}${m[2]}');
    msg = redactCredentials(msg.trim());
    final hint = switch (msg) {
      final t when t.contains('EOF') || t.contains('connection reset') => '连接被订阅服务器断开（可能被拦截或需要换网络）',
      final t when t.contains('no such host') || t.contains('dns resolve') => '无法解析订阅域名',
      final t when t.contains('timeout') || t.contains('deadline') => '连接订阅服务器超时',
      final t when t.contains('x509') || t.contains('certificate') => '订阅服务器证书无效',
      final t when RegExp(r'\b(401|403)\b').hasMatch(t) => '订阅被拒绝（链接失效或已过期）',
      final t when RegExp(r'\b404\b').hasMatch(t) => '订阅链接不存在',
      final t when t.contains('yaml') || t.contains('parse') || t.contains('proxies') => '订阅内容无法识别',
      _ => null,
    };
    if (msg.isEmpty) return 'mihomo 返回 $status';
    return hint == null ? msg : '$hint（$msg）';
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
      if (s >= 400) throw MihomoException(describeControllerError(s, r.data), status: s);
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
    // Plain nodes. mihomo's /proxies only lists inline `proxies:`; nodes loaded from a
    // subscription (proxy-providers) appear only under /providers/proxies, so merge both.
    const groupTypes = ['Selector', 'URLTest', 'Fallback', 'LoadBalance', 'Relay'];
    int? historyDelay(Map p) {
      final h = p['history'] as List?;
      return h == null || h.isEmpty ? null : ((h.last as Map)['delay'] as num?)?.toInt();
    }

    final nodes = <Map<String, dynamic>>[];
    final seen = <String>{};
    void addNode(String name, Map p) {
      if (builtin.contains(name) || groupTypes.contains('${p['type']}') || !seen.add(name)) return;
      nodes.add({'name': name, 'type': p['type'], 'delay': historyDelay(p)});
    }

    for (final e in all.entries) {
      if (e.value is Map) addNode(e.key, e.value as Map);
    }
    final providers = <Map<String, dynamic>>[];
    _nodeProvider.clear();
    try {
      final pv = await _ctl('GET', '/providers/proxies') as Map;
      for (final e in ((pv['providers'] as Map?) ?? const {}).entries) {
        final m = (e.value as Map).cast<String, dynamic>();
        if (m['vehicleType'] == 'Compatible') continue;
        final list = (m['proxies'] as List?) ?? const [];
        for (final p in list.whereType<Map>()) {
          addNode('${p['name']}', p);
          _nodeProvider['${p['name']}'] = '${e.key}';
        }
        providers.add({'name': e.key, 'vehicle': m['vehicleType'], 'count': list.length, 'updatedAt': m['updatedAt']});
      }
    } catch (_) {}
    // Group members now know their protocol and last delay too.
    final byName = {for (final n in nodes) n['name']: n};
    for (final g in groups) {
      for (final m in (g['all'] as List).cast<Map<String, dynamic>>()) {
        final n = byName[m['name']];
        if (n == null) continue;
        m['type'] ??= n['type'];
        m['delay'] ??= n['delay'];
      }
    }
    String? hint;
    if (nodes.isEmpty) {
      hint = providerError != null ? '订阅拉取失败：$providerError' : '尚无可用节点，请检查订阅地址及网络后更新订阅';
    }
    return {'groups': groups, 'nodes': nodes, 'providers': providers, 'hint': hint, ...describe()};
  }

  Future<void> select(String group, String name) async {
    if (name.isEmpty) throw const FormatException('节点名为空');
    await _ctl('PUT', '/proxies/${Uri.encodeComponent(group)}', body: {'name': name});
    // Drop live connections so the new node takes effect for open streams.
    await _ctl('DELETE', '/connections').catchError((_) => null);
  }

  static const _probeUrl = 'https://www.gstatic.com/generate_204';
  static const _probeTimeoutMs = 5000;

  /// Node → provider, from the last [proxies] call. Nodes that come from a subscription are
  /// not addressable under `/proxies/{name}` (404); they are tested via their provider.
  final _nodeProvider = <String, String>{};

  /// Latency of every node, tested concurrently. Returns name → ms, with 0 for a timeout or
  /// failure, so the UI can show 超时 instead of silently leaving the old value.
  Future<Map<String, int>> testAll() async {
    if (_nodeProvider.isEmpty) await proxies();
    final groups = await _ctl('GET', '/proxies') as Map;
    final all = ((groups['proxies'] as Map?) ?? const {}).cast<String, dynamic>();
    final names = <String>{..._nodeProvider.keys};
    for (final e in all.entries) {
      final t = '${(e.value as Map)['type']}';
      if (!_builtin.contains(e.key) && !_groupTypes.contains(t)) names.add(e.key);
    }
    final out = <String, int>{for (final n in names) n: 0};
    // One request per group tests its members in parallel inside the core.
    final tested = <String>{};
    await Future.wait([
      for (final e in all.entries)
        if (_groupTypes.contains('${(e.value as Map)['type']}') && e.key != 'GLOBAL')
          _groupDelayRaw(e.key)
              .then((m) {
                m.forEach((k, v) {
                  if (names.contains(k)) {
                    out[k] = v;
                    tested.add(k);
                  }
                });
              })
              .catchError((_) {}),
    ]);
    // Nodes outside every group: test one by one, a few at a time.
    final rest = names.where((n) => !tested.contains(n)).toList();
    for (var i = 0; i < rest.length; i += 8) {
      await Future.wait([for (final n in rest.skip(i).take(8)) proxyDelay(n).then((v) => out[n] = v).catchError((_) => 0)]);
    }
    return out;
  }

  Future<Map<String, int>> _groupDelayRaw(String group) async {
    try {
      final v = await _ctl('GET', '/group/${Uri.encodeComponent(group)}/delay?url=${Uri.encodeQueryComponent(_probeUrl)}&timeout=$_probeTimeoutMs', timeout: const Duration(seconds: 20));
      return {
        if (v is Map)
          for (final e in v.entries)
            if (e.value is num) '${e.key}': (e.value as num).toInt(),
      };
    } on MihomoException catch (e) {
      // 504 "all proxies timeout": every member timed out.
      if (e.status == 503 || e.status == 504) return {};
      rethrow;
    }
  }

  Future<Map<String, dynamic>> groupDelay(String group) async {
    final m = await _groupDelayRaw(group);
    return {'delays': m};
  }

  /// One node. 0 = timeout / unreachable.
  Future<int> proxyDelay(String name) async {
    final q = 'url=${Uri.encodeQueryComponent(_probeUrl)}&timeout=$_probeTimeoutMs';
    final provider = _nodeProvider[name];
    try {
      if (provider != null) {
        // Provider node: run its health check, then read the recorded delay.
        await _ctl('GET', '/providers/proxies/${Uri.encodeComponent(provider)}/${Uri.encodeComponent(name)}/healthcheck?$q', timeout: const Duration(seconds: 10));
        final v = await _ctl('GET', '/providers/proxies/${Uri.encodeComponent(provider)}/${Uri.encodeComponent(name)}');
        final h = v is Map ? v['history'] as List? : null;
        return h == null || h.isEmpty ? 0 : (((h.last as Map)['delay'] as num?)?.toInt() ?? 0);
      }
      final v = await _ctl('GET', '/proxies/${Uri.encodeComponent(name)}/delay?$q', timeout: const Duration(seconds: 10));
      return v is Map ? ((v['delay'] as num?)?.toInt() ?? 0) : 0;
    } on MihomoException catch (e) {
      if (e.status == 503 || e.status == 504 || e.status == 408) return 0;
      rethrow;
    }
  }

  static const _builtin = {'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'PASS-RULE', 'COMPATIBLE', 'GLOBAL'};
  static const _groupTypes = ['Selector', 'URLTest', 'Fallback', 'LoadBalance', 'Relay'];

  /// Proxy URL including credentials for clients that need it inline (mpv).
  String? get proxyUrl => httpPort == null ? null : 'http://$_proxyUser:$_proxyPass@127.0.0.1:$httpPort';
}

class MihomoException implements Exception {
  const MihomoException(this.message, {this.status});
  final String message;
  final int? status;
  @override
  String toString() => message;
}

extension MihomoProxy on MihomoService {
  OutboundProxy? get outbound => httpPort == null ? null : OutboundProxy(scheme: 'http', host: '127.0.0.1', port: httpPort!, username: proxyUser, password: proxyPass);
}
