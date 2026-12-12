import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

import '../../app/app_state.dart';
import '../settings/fonts.dart';
import '../settings/mihomo_service.dart';
import '../../app/services.dart';
import '../../app/redaction.dart';
import '../../data/danmaku/danmaku_api.dart';
import '../../data/emby/server_config.dart';
import '../../data/store/settings.dart';

class ConsoleError implements Exception {
  const ConsoleError(this.status, this.message);
  final int status;
  final String message;
}

/// Phone web console served by the TV ("扫码配置").
///
/// Typing on a remote is impractical, so the TV shows a QR; scanning it opens this
/// console on a phone in the same LAN, where every setting, server, danmaku source,
/// proxy / mihomo node, WebDAV, Trakt, font upload and search input can be edited.
///
/// Security: off by default (or explicit autostart), binds one private LAN IPv4 only,
/// stops after idle minutes; single-use 128-bit pairing code in the URL fragment,
/// exchanged once for a session; sessions revocable from the TV and by phone logout;
/// constant-time compares; IP lockout; strict CSP; bundled assets only; saved secrets
/// are never echoed back (only "isSet").
class ConsoleServer {
  ConsoleServer(this.app);
  final AppState app;
  late Services svc;

  HttpServer? _server;
  String? _pairCode;
  final _sessions = <String, DateTime>{};
  final _failures = <String, ({int count, DateTime until})>{};
  Future<void> _lifecycle = Future.value();
  Timer? _idle;
  DateTime _lastActivity = DateTime.now();
  static const port = 8790;
  static const _maxBodyBytes = 1024 * 1024;
  static const _maxFailureEntries = 256;

  final changes = ChangeNotifier();
  final sessionCount = ValueNotifier<int>(0);
  final _searchInput = StreamController<String>.broadcast();
  final _danmakuSearchInput = StreamController<String>.broadcast();
  Stream<String> get searchInput => _searchInput.stream;
  Stream<String> get danmakuSearchInput => _danmakuSearchInput.stream;

  /// What the TV is currently asking the phone for (server / search / danmaku / ...);
  /// the console opens that tab first.
  String? purpose;

  bool get running => _server != null;
  String? address;
  String? error;

  String? get pairingUrl => running && address != null && _pairCode != null ? 'http://$address:${_server!.port}/#pair=$_pairCode${purpose == null ? '' : '&tab=$purpose'}' : null;
  String? get displayUrl => running && address != null ? 'http://$address:${_server!.port}' : null;

  bool _disposed = false;
  void _notify() {
    if (_disposed) return;
    sessionCount.value = _sessions.length;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    changes.notifyListeners();
  }

  static final _rng = Random.secure();
  static String _secret([int bytes = 16]) => base64Url.encode(List<int>.generate(bytes, (_) => _rng.nextInt(256))).replaceAll('=', '');

  static bool isLanAddress(String host) {
    final ip = InternetAddress.tryParse(host);
    if (ip == null || ip.type != InternetAddressType.IPv4) return false;
    final b = ip.rawAddress;
    return b[0] == 10 || (b[0] == 192 && b[1] == 168) || (b[0] == 172 && b[1] >= 16 && b[1] <= 31);
  }

  static Future<String?> lanAddress() async {
    final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
    String? fallback;
    for (final i in interfaces) {
      for (final a in i.addresses) {
        final ip = a.address;
        final private = isLanAddress(ip);
        if (private && RegExp(r'^(wlan|eth|en|wl)').hasMatch(i.name)) return ip;
        if (private) fallback ??= ip;
      }
    }
    return fallback;
  }

  Future<T> _withLock<T>(Future<T> Function() action) {
    final result = _lifecycle.then((_) => action());
    _lifecycle = result.then<void>((_) {}, onError: (_, _) {});
    return result;
  }

  Future<void> start({String? bindAddress}) => _withLock(() => _start(bindAddress: bindAddress));

  Future<void> _start({String? bindAddress}) async {
    if (running) return;
    error = null;
    try {
      address = bindAddress ?? await lanAddress();
      if (address != null && !isLanAddress(address!) && address != '127.0.0.1') throw const FormatException('需要局域网 IPv4 地址');
      if (address == null) {
        error = '未找到局域网 IPv4 地址，请确认电视已连接 Wi-Fi 或有线网络';
        _notify();
        return;
      }
      _pairCode = _secret();
      final handler = const Pipeline().addMiddleware(_securityHeaders).addHandler(_router().call);
      SocketException? last;
      for (var p = port; p < port + 10 && _server == null; p++) {
        try {
          _server = await shelf_io.serve(handler, address!, p, shared: false);
        } on SocketException catch (e) {
          last = e;
        }
      }
      if (_server == null) throw last!;
      _server!.autoCompress = true;
      _touch();
      _idle = Timer.periodic(const Duration(minutes: 1), (_) {
        if (DateTime.now().difference(_lastActivity) > Duration(minutes: app.settings.i('console.idleMinutes'))) stop();
      });
    } on SocketException catch (e) {
      _server = null;
      error = '无法启动：${e.osError?.message ?? e.message}';
    }
    _notify();
  }

  Future<void> stop() => _withLock(() async {
    _idle?.cancel();
    _idle = null;
    final s = _server;
    _server = null;
    _sessions.clear();
    _failures.clear();
    _pairCode = null;
    await s?.close(force: true);
    _notify();
  });

  Future<void> shutdown() async {
    await stop();
    _disposed = true;
    await _searchInput.close();
    await _danmakuSearchInput.close();
    changes.dispose();
    sessionCount.dispose();
  }

  void revokeAll() {
    _sessions.clear();
    refreshPairCode();
  }

  void refreshPairCode() {
    if (!running) return;
    _pairCode = _secret();
    _notify();
  }

  void _touch() => _lastActivity = DateTime.now();

  static Handler _securityHeaders(Handler inner) => (request) async {
    final response = await inner(request);
    return response.change(
      headers: {
        'x-content-type-options': 'nosniff',
        'referrer-policy': 'no-referrer',
        'x-frame-options': 'DENY',
        'cache-control': 'no-store',
        'content-security-policy':
            "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data: https: http:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
      },
    );
  };

  static bool _eq(String a, String b) {
    var diff = a.length ^ b.length;
    for (var i = 0; i < max(a.length, b.length); i++) {
      diff |= (i < a.length ? a.codeUnitAt(i) : 0) ^ (i < b.length ? b.codeUnitAt(i) : 0);
    }
    return diff == 0;
  }

  String _ip(Request r) => (r.context['shelf.io.connection_info'] as HttpConnectionInfo?)?.remoteAddress.address ?? 'unknown';
  bool _locked(String ip) => (_failures[ip]?.until.isAfter(DateTime.now())) ?? false;

  void _fail(String ip) {
    final now = DateTime.now();
    _failures.removeWhere((_, f) => !f.until.isAfter(now) && f.count == 0);
    if (_failures.length >= _maxFailureEntries && !_failures.containsKey(ip)) {
      final oldest = _failures.entries.reduce((a, b) => a.value.until.isBefore(b.value.until) ? a : b);
      _failures.remove(oldest.key);
    }
    final f = _failures[ip];
    final count = (f?.count ?? 0) + 1;
    _failures[ip] = count >= 10 ? (count: 0, until: now.add(const Duration(minutes: 1))) : (count: count, until: f?.until ?? DateTime(0));
  }

  static Response _json(Object? body, [int status = 200]) => Response(status, body: jsonEncode(body), headers: {'content-type': 'application/json; charset=utf-8'});
  static Response _err(int status, String message) => _json({'error': redactCredentials(message)}, status);

  Future<List<int>> _bytes(Request r, int limit) async {
    if (r.contentLength case final length? when length > limit) throw const ConsoleError(413, '请求过大');
    final b = BytesBuilder(copy: false);
    var n = 0;
    await for (final c in r.read()) {
      n += c.length;
      if (n > limit) throw const ConsoleError(413, '请求过大');
      b.add(c);
    }
    return b.takeBytes();
  }

  Future<Map<String, dynamic>> _body(Request r) async {
    final text = utf8.decode(await _bytes(r, _maxBodyBytes));
    if (text.isEmpty) return {};
    final v = jsonDecode(text);
    if (v is! Map<String, dynamic>) throw const FormatException('需要 JSON 对象');
    return v;
  }

  String? _session(Request r) {
    final h = r.headers['authorization'] ?? '';
    final t = h.startsWith('Bearer ') ? h.substring(7) : '';
    for (final s in _sessions.keys) {
      if (_eq(s, t)) return s;
    }
    return null;
  }

  Handler _api(FutureOr<Object?> Function(Request) fn) => (request) async {
    final ip = _ip(request);
    if (_locked(ip)) return _err(429, '尝试次数过多，请一分钟后再试');
    final token = _session(request);
    if (token == null) {
      _fail(ip);
      return _err(401, '未配对或会话已失效，请在电视上重新扫码');
    }
    _failures.remove(ip);
    _sessions[token] = DateTime.now();
    if (request.method != 'GET' || request.headers['x-interaction'] == '1') _touch();
    try {
      final v = await fn(request);
      return v is Response ? v : (v == null ? Response(204) : _json(v));
    } on FormatException catch (e) {
      return _err(400, e.message);
    } on ConsoleError catch (e) {
      return _err(e.status, e.message);
    } on MihomoException catch (e) {
      // Core-side failure (e.g. subscription pull): report it as a gateway error with
      // the already-redacted, human-readable message.
      return _err(502, e.message);
    } catch (e) {
      return _err(502, '$e');
    }
  };

  static const _assets = {
    '/': ('index.html', 'text/html; charset=utf-8'),
    '/app.js': ('app.js', 'text/javascript; charset=utf-8'),
    '/app.css': ('app.css', 'text/css; charset=utf-8'),
    '/vendor/preact-htm.mjs': ('vendor/preact-htm.mjs', 'text/javascript; charset=utf-8'),
    '/vendor/pico.min.css': ('vendor/pico.min.css', 'text/css; charset=utf-8'),
    '/favicon.svg': ('favicon.svg', 'image/svg+xml'),
    '/icon.png': ('icon.png', 'image/png'),
  };

  Map<String, dynamic> _serverJson(ServerConfig s) => {
    ...s.toJson(withSecrets: false),
    'passwordSet': s.password.isNotEmpty,
    'loggedIn': s.isLoggedIn,
    'active': s.id == app.servers.activeId,
    'displayAddress': s.displayAddress,
  };

  ServerConfig _serverFrom(Map<String, dynamic> b, ServerConfig? base) {
    for (final k in ['alias', 'protocol', 'host', 'path', 'username', 'password', 'note', 'iconUrl']) {
      if (b.containsKey(k) && b[k] != null && b[k] is! String) throw FormatException('$k 必须是字符串');
    }
    final port = b['port'] is num ? (b['port'] as num).toInt() : int.tryParse('${b['port'] ?? ''}');
    final e = Endpoint.normalize('${b['protocol'] ?? base?.protocol ?? 'http'}', '${b['host'] ?? base?.host ?? ''}', port ?? base?.port ?? 8096, '${b['path'] ?? base?.path ?? ''}');
    if (e.host.isEmpty) throw const FormatException('请填写服务器地址');
    if (e.port < 1 || e.port > 65535) throw const FormatException('端口无效');
    final routes = b['backupRoutes'] is List
        ? (b['backupRoutes'] as List).whereType<Map>().map((m) => BackupRoute.fromJson(m.cast())).where((r) => r.host.isNotEmpty).take(10).toList()
        : base?.backupRoutes ?? const <BackupRoute>[];
    final pw = b['password'] is String && (b['password'] as String).isNotEmpty ? b['password'] as String : (base?.password ?? '');
    final user = '${b['username'] ?? base?.username ?? ''}'.trim();
    final s = (base ?? ServerConfig(alias: '', protocol: e.protocol, host: e.host, port: e.port)).copyWith(
      alias: '${b['alias'] ?? base?.alias ?? ''}'.trim(),
      protocol: e.protocol,
      host: e.host,
      port: e.port,
      path: e.path,
      username: user,
      password: pw,
      note: '${b['note'] ?? base?.note ?? ''}',
      iconUrl: (b['iconUrl'] as String?)?.trim().isEmpty == true ? null : (b['iconUrl'] as String? ?? base?.iconUrl),
      trustAllCerts: b['trustAllCerts'] is bool ? b['trustAllCerts'] as bool : base?.trustAllCerts,
      directOnly: b['directOnly'] is bool ? b['directOnly'] as bool : base?.directOnly,
      enableStrmDirectPlay: b['enableStrmDirectPlay'] is bool ? b['enableStrmDirectPlay'] as bool : base?.enableStrmDirectPlay,
      backupRoutes: routes,
      clearSession: base != null && (base.primaryEndpoint.display != e.display || base.username != user || base.password != pw),
    );
    return s;
  }

  Map<String, dynamic> state() => {
    'app': {'name': '柴柴TV', 'version': app.appVersion},
    'purpose': purpose,
    'settings': app.settings.describe(),
    'servers': [for (final s in app.servers.servers) _serverJson(s)],
    'danmakuSources': [for (final s in app.danmakuSources) s.toJson()],
    'maxDanmakuSources': maxDanmakuSources,
    'fonts': svc.fonts.names,
    'mihomo': svc.mihomo.describe(),
    'trakt': {'authorized': svc.trakt.accessToken != null, 'username': svc.trakt.username},
    'webdav': app.settings.blob<Map>('webdav.last'),
    'dlna': {'running': svc.dlna.running, 'name': app.settings.s('dlna.name')},
    'update': svc.update.available.value == null ? null : {'version': svc.update.available.value!.label, 'notes': svc.update.available.value!.notes},
  };

  Router _router() {
    final r = Router();
    for (final e in _assets.entries) {
      r.get(e.key, (Request _) async {
        final data = await rootBundle.load('assets/console/${e.value.$1}');
        return Response.ok(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), headers: {'content-type': e.value.$2});
      });
    }

    r.post('/pair', (Request request) async {
      final ip = _ip(request);
      if (_locked(ip)) return _err(429, '尝试次数过多，请一分钟后再试');
      final Map<String, dynamic> body;
      try {
        body = await _body(request);
      } on FormatException catch (e) {
        return _err(400, e.message);
      } on ConsoleError catch (e) {
        return _err(e.status, e.message);
      }
      final code = '${body['code'] ?? ''}';
      if (_pairCode == null || !_eq(code, _pairCode!)) {
        _fail(ip);
        return _err(403, '配对码无效或已被使用，请在电视上刷新二维码后重新扫描');
      }
      _pairCode = _secret();
      final session = _secret(24);
      _sessions[session] = DateTime.now();
      _failures.remove(ip);
      if (_sessions.length > 8) {
        final oldest = _sessions.entries.reduce((a, b) => a.value.isBefore(b.value) ? a : b);
        _sessions.remove(oldest.key);
      }
      _touch();
      _notify();
      app.toast('手机已连接');
      return _json({'session': session});
    });

    r.delete(
      '/api/session',
      _api((req) {
        final t = _session(req);
        if (t != null) _sessions.remove(t);
        _notify();
        return null;
      }),
    );

    r.get('/api/state', _api((_) => state()));

    // ---- settings ----
    r.put(
      '/api/settings',
      _api((req) async {
        final b = await _body(req);
        final values = (b['values'] as Map?)?.cast<String, Object?>() ?? b.cast<String, Object?>();
        final err = await app.settings.setMany(values);
        if (err != null) throw FormatException(err);
        app.toast('手机已更新 ${values.length} 项设置');
        return state();
      }),
    );

    // ---- servers ----
    r.post(
      '/api/servers',
      _api((req) async {
        final b = await _body(req);
        final s = _serverFrom(b, null);
        if (b['login'] == true) {
          try {
            final n = await app.login(s);
            app.toast('已添加并登录「${n.title}」');
            return {'ok': true, 'server': _serverJson(n)};
          } catch (e) {
            await app.servers.upsert(s);
            return {'ok': true, 'server': _serverJson(s), 'warning': redactCredentials('已保存，但登录失败：$e')};
          }
        }
        await app.servers.upsert(s);
        app.toast('已添加服务器「${s.title}」');
        return {'ok': true, 'server': _serverJson(s)};
      }),
    );
    r.put(
      '/api/servers/<id>',
      _api((req) async {
        final id = req.params['id']!;
        final base = app.servers.byId(id) ?? (throw const ConsoleError(404, '服务器不存在'));
        final b = await _body(req);
        final s = _serverFrom(b, base);
        if (b['login'] == true) {
          try {
            final n = await app.login(s);
            return {'ok': true, 'server': _serverJson(n)};
          } catch (e) {
            await app.servers.upsert(s);
            return {'ok': true, 'server': _serverJson(s), 'warning': redactCredentials('已保存，但登录失败：$e')};
          }
        }
        await app.servers.upsert(s);
        return {'ok': true, 'server': _serverJson(s)};
      }),
    );
    r.delete(
      '/api/servers/<id>',
      _api((req) async {
        await app.servers.remove(req.params['id']!);
        return null;
      }),
    );
    r.post(
      '/api/servers/<id>/activate',
      _api((req) async {
        final s = app.servers.byId(req.params['id']!) ?? (throw const ConsoleError(404, '服务器不存在'));
        if (!s.isLoggedIn) throw const ConsoleError(409, '请先登录此服务器');
        await app.switchServer(s.id);
        svc.navigate?.call('/home');
        return null;
      }),
    );
    r.post(
      '/api/servers/<id>/route',
      _api((req) async {
        final s = app.servers.byId(req.params['id']!) ?? (throw const ConsoleError(404, '服务器不存在'));
        final b = await _body(req);
        final rid = b['routeId'] as String?;
        if (rid != null && rid.isNotEmpty && !s.backupRoutes.any((x) => x.id == rid)) throw const FormatException('线路不存在');
        await app.switchRoute(s, rid == null || rid.isEmpty ? null : rid);
        return null;
      }),
    );
    r.post(
      '/api/servers/<id>/test',
      _api((req) async {
        final s = app.servers.byId(req.params['id']!) ?? (throw const ConsoleError(404, '服务器不存在'));
        final sw = Stopwatch()..start();
        final c = app.clientFor(s);
        try {
          final info = await c.publicInfo();
          return {'ok': true, 'ms': sw.elapsedMilliseconds, 'name': info.serverName, 'version': info.version, 'product': info.productName};
        } finally {
          c.close();
        }
      }),
    );

    // ---- danmaku sources ----
    r.put(
      '/api/danmaku-sources',
      _api((req) async {
        final b = await _body(req);
        final list = b['sources'];
        if (list is! List) throw const FormatException('sources 必须是数组');
        if (list.length > maxDanmakuSources) throw const FormatException('最多配置 $maxDanmakuSources 个弹幕 API');
        final out = <DanmakuSource>[];
        for (final m in list.whereType<Map>()) {
          final s = DanmakuSource.fromJson(m.cast());
          final u = Uri.tryParse(s.base);
          if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) throw FormatException('「${s.name}」地址无效');
          out.add(DanmakuSource(name: s.name.trim().isEmpty ? u.host : s.name.trim(), url: s.base, enabled: s.enabled));
        }
        await app.setDanmakuSources(out);
        return state();
      }),
    );
    r.post(
      '/api/danmaku-sources/test',
      _api((req) async {
        final b = await _body(req);
        final s = DanmakuSource(name: 'test', url: '${b['url'] ?? ''}');
        final api = app.danmakuApi(s);
        final sw = Stopwatch()..start();
        try {
          final r = await api.searchEpisodes('进击的巨人').timeout(const Duration(seconds: 12));
          return {'ok': true, 'ms': sw.elapsedMilliseconds, 'results': r.length};
        } finally {
          api.close();
        }
      }),
    );

    // ---- server icon libraries (fetched by the TV so the phone needs no CORS) ----
    r.get(
      '/api/icons/libraries',
      _api(
        (_) => {
          'libraries': [
            for (final s in svc.icons.sources) {'url': s.url, 'title': s.title, 'note': s.note, 'builtin': s.builtin},
          ],
        },
      ),
    );
    r.get(
      '/api/icons/library',
      _api((req) async {
        final url = req.url.queryParameters['url'] ?? '';
        if (!svc.icons.sources.any((s) => s.url == url)) throw const ConsoleError(404, '未知的图标库');
        final l = await svc.icons.load(url);
        return {
          'name': l.name,
          'description': l.description,
          'icons': [
            for (final i in l.icons) {'name': i.name, 'url': i.url},
          ],
        };
      }),
    );

    // ---- input relays ----
    r.post(
      '/api/input/search',
      _api((req) async {
        final q = '${(await _body(req))['q'] ?? ''}'.trim();
        if (q.isEmpty || q.length > 200) throw const FormatException('关键词无效');
        if (purpose == 'search' && _searchInput.hasListener) {
          _searchInput.add(q);
        } else {
          svc.navigate?.call('/home?tab=search&q=${Uri.encodeQueryComponent(q)}');
        }
        return null;
      }),
    );
    r.post(
      '/api/input/danmaku-search',
      _api((req) async {
        final q = '${(await _body(req))['q'] ?? ''}'.trim();
        if (q.isEmpty || q.length > 200) throw const FormatException('关键词无效');
        if (purpose != 'danmaku' || !_danmakuSearchInput.hasListener) throw const ConsoleError(409, '请先在播放器中打开扫码搜索');
        _danmakuSearchInput.add(q);
        return null;
      }),
    );

    // ---- fonts ----
    r.post(
      '/api/fonts',
      _api((req) async {
        final name = req.url.queryParameters['name'] ?? '';
        if ((req.contentLength ?? 0) > FontService.maxBytes) throw const ConsoleError(413, '字体文件超过 40 MB');
        final saved = await svc.fonts.save(name, req.read());
        app.toast('已导入字体 $saved');
        return {'name': saved, 'fonts': svc.fonts.names};
      }),
    );
    r.delete(
      '/api/fonts/<name>',
      _api((req) async {
        await svc.fonts.delete(req.params['name']!);
        return {'fonts': svc.fonts.names};
      }),
    );

    // ---- webdav ----
    r.post(
      '/api/webdav/<op>',
      _api((req) async {
        switch (req.params['op']) {
          case 'test':
            await svc.webdav.test();
            return {'ok': true};
          case 'backup':
            return {'ok': true, 'path': await svc.webdav.backup()};
          case 'peek':
            final p = await svc.webdav.peek();
            return {'exportedAt': p['exportedAt'], 'servers': p['servers'], 'settings': p['settings']};
          case 'restore':
            await svc.webdav.restore();
            app.toast('已从 WebDAV 恢复');
            return state();
        }
        throw const ConsoleError(404, '未知操作');
      }),
    );

    // ---- backup file (local) ----
    r.get(
      '/api/backup',
      _api(
        (req) => Response.ok(
          app.exportBackupJson(secrets: req.url.queryParameters['secrets'] == '1'),
          headers: {'content-type': 'application/json; charset=utf-8', 'content-disposition': 'attachment; filename="chaichai-tv-backup.json"'},
        ),
      ),
    );
    r.post(
      '/api/backup',
      _api((req) async {
        final b = await _body(req);
        await app.importBackup(b);
        app.toast('已导入备份');
        return state();
      }),
    );

    // ---- trakt ----
    r.post(
      '/api/trakt/logout',
      _api((_) async {
        await svc.trakt.logout();
        return null;
      }),
    );

    // ---- mihomo ----
    r.post(
      '/api/mihomo/subscription',
      _api((req) async {
        final b = await _body(req);
        final url = '${b['url'] ?? ''}'.trim();
        await svc.mihomo.setSubscription(url);
        return svc.mihomo.describe();
      }),
    );
    r.post(
      '/api/mihomo/config',
      _api((req) async {
        final b = await _body(req);
        final yaml = '${b['yaml'] ?? ''}';
        final r = await svc.mihomo.applyConfig(yaml, activate: b['activate'] == true);
        return r;
      }),
    );
    r.post(
      '/api/mihomo/<op>',
      _api((req) async {
        final op = req.params['op']!;
        switch (op) {
          case 'start':
            await svc.mihomo.start();
          case 'stop':
            await svc.mihomo.stop();
          case 'update':
            await svc.mihomo.updateSubscription();
          default:
            throw const ConsoleError(404, '未知操作');
        }
        return svc.mihomo.describe();
      }),
    );
    r.get('/api/mihomo/proxies', _api((_) => svc.mihomo.proxies()));
    r.put(
      '/api/mihomo/group/<group>',
      _api((req) async {
        final b = await _body(req);
        await svc.mihomo.select(req.params['group']!, '${b['name'] ?? ''}');
        return svc.mihomo.proxies();
      }),
    );
    r.get('/api/mihomo/group/<group>/delay', _api((req) => svc.mihomo.groupDelay(req.params['group']!)));
    r.get('/api/mihomo/proxy/<name>/delay', _api((req) async => {'delay': await svc.mihomo.proxyDelay(req.params['name']!)}));
    r.post('/api/mihomo/delay', _api((_) async => {'delays': await svc.mihomo.testAll()}));

    // ---- misc ----
    r.post(
      '/api/update/check',
      _api((_) async {
        final u = await svc.update.check();
        return {'version': u?.label, 'notes': u?.notes, 'current': '${app.appVersion}（构建 ${app.appBuild}）'};
      }),
    );
    // Starts download + install on the TV; the TV shows the system installer to confirm.
    r.post(
      '/api/update/install',
      _api((_) async {
        final u = svc.update.available.value ?? await svc.update.check();
        if (u == null) return {'started': false, 'message': '已是最新版本'};
        unawaited(svc.update.downloadAndInstall(u).then(app.toast, onError: (Object e) => app.toast('$e', error: true)));
        return {'started': true, 'message': '电视正在下载 ${u.label}，完成后请在电视上确认安装'};
      }),
    );
    r.post('/api/memory/clear', _api((_) async => {'cleared': await app.memory.clear()}));
    r.post(
      '/api/navigate',
      _api((req) async {
        final loc = '${(await _body(req))['to'] ?? ''}';
        const allowed = ['/home', '/servers', '/settings', '/aggregate', '/livetv'];
        if (!allowed.contains(loc)) throw const FormatException('不允许的页面');
        svc.navigate?.call(loc);
        return null;
      }),
    );
    r.post(
      '/api/play-url',
      _api((req) async {
        final b = await _body(req);
        final url = '${b['url'] ?? ''}'.trim();
        final u = Uri.tryParse(url);
        if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) throw const FormatException('只支持 http/https 地址');
        svc.playUrl(url, '${b['title'] ?? '手机推送'}');
        return null;
      }),
    );
    return r;
  }

  // Used by settings registry for console-side descriptions.
  static List<SettingDef> get defs => settingDefs;
}
