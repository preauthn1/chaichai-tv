import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../data/danmaku/danmaku_api.dart';
import '../data/emby/emby_client.dart';
import '../data/emby/models.dart';
import '../data/emby/server_config.dart';
import '../data/store/memory_store.dart';
import '../data/store/server_store.dart';
import '../data/store/settings.dart';
import 'theme.dart';
import 'redaction.dart';

/// Transient on-screen message (shown by the shell as an InfoBar).
class Toast {
  Toast(this.message, {this.error = false}) : at = DateTime.now();
  final String message;
  final bool error;
  final DateTime at;
}

/// Hook implemented by MihomoService so the app can route traffic through the
/// app-local mihomo listener without depending on the native layer here.
abstract class MihomoHook {
  /// Loopback HTTP proxy port of the running core, or null when stopped.
  int? get httpPort;
  String? get proxyUser;
  String? get proxyPass;
  Future<void> ensureRunning();
}

/// Root application state. Widgets listen to it; it owns stores and API clients.
class AppState extends ChangeNotifier {
  AppState({required this.settings, required this.servers, required this.memory, required this.secrets});

  final Settings settings;
  final ServerStore servers;
  final MemoryStore memory;
  final SecretBox secrets;
  MihomoHook? mihomo;

  String appVersion = '0.0.0';

  /// Android versionCode (CI run number); in-app updates compare this.
  int appBuild = 0;
  final toasts = ValueNotifier<Toast?>(null);
  EmbyClient? _client;
  String? _clientKey;
  StreamSubscription<ServerConfig>? _unauthorized;
  bool _disposed = false;

  static Future<AppState> create({SecretBox? secrets}) async {
    final box = secrets ?? const _LazySecure();
    final settings = await Settings.load(box);
    final store = ServerStore(settings, box);
    await store.load();
    final s = AppState(settings: settings, servers: store, memory: MemoryStore(settings), secrets: box);
    try {
      final info = await PackageInfo.fromPlatform();
      s.appVersion = info.version;
      s.appBuild = int.tryParse(info.buildNumber) ?? 0;
    } catch (_) {}
    settings.addListener(s._onSettings);
    store.addListener(s._onServers);
    s._unauthorized = EmbyClient.unauthorized.listen(s._onUnauthorized);
    return s;
  }

  void _onSettings() {
    if (_keyFor(servers.active) != _clientKey) _dropClient();
    _notify();
  }

  void _onServers() {
    final known = servers.servers.map((s) => s.id).toSet();
    _lastUnauthorized.removeWhere((id, _) => !known.contains(id));
    homeCache.clear();
    final key = _keyFor(servers.active);
    if (key != _clientKey) _dropClient();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void toast(String msg, {bool error = false}) {
    if (!_disposed) toasts.value = Toast(redactCredentials(msg), error: error);
  }

  // ---------- appearance ----------
  Palette get palette => Palette.resolve(
    preset: settings.s('theme.preset') == 'light' ? ThemePreset.light : ThemePreset.dark,
    darkStyle: DarkStyle.byKey(settings.s('theme.dark')),
    lightStyle: LightStyle.byKey(settings.s('theme.light')),
    glow: GlowPosition.byKey(settings.s('theme.glow')),
    accentFollowsTheme: settings.b('theme.accentFollows'),
  );

  // ---------- network ----------
  /// Proxy for a request class. `media` = Emby server traffic, `external` = everything else.
  OutboundProxy? proxyFor({required bool media}) {
    final mode = settings.s('net.mode');
    final scope = settings.s('proxy.scope');
    if (scope == 'external' && media) return null;
    if (scope == 'media' && !media) return null;
    if (mode == 'mihomo') return _mihomoProxy;
    if (mode == 'proxy') {
      final host = settings.s('proxy.host').trim();
      if (host.isEmpty) return OutboundProxy.unavailable;
      if (settings.s('proxy.protocol') == 'socks5') {
        // dart:io only speaks HTTP CONNECT; SOCKS5 upstreams are bridged by the local
        // mihomo core (which converts to a loopback HTTP listener).
        return _mihomoProxy;
      }
      final user = settings.s('proxy.username');
      return OutboundProxy(scheme: 'http', host: host, port: settings.i('proxy.port'), username: user.isEmpty ? null : user, password: settings.s('proxy.password'));
    }
    return null;
  }

  OutboundProxy? get _mihomoProxy {
    final p = mihomo?.httpPort;
    return p == null ? OutboundProxy.unavailable : OutboundProxy(scheme: 'http', host: '127.0.0.1', port: p, username: mihomo!.proxyUser, password: mihomo!.proxyPass);
  }

  OutboundProxy? proxyForHost(String host, {required bool media}) => _bypass(host) ? null : proxyFor(media: media);

  bool _bypass(String host) {
    if (!settings.b('proxy.bypassLan')) return false;
    final h = host.toLowerCase();
    if (h == '::1' || h == 'localhost' || h.endsWith('.local') || h.endsWith('.lan')) return true;
    if (h.contains(':') && (h.startsWith('fc') || h.startsWith('fd') || h.startsWith('fe80:'))) return true;
    final p = h.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.any((e) => e == null)) return false;
    final a = p[0]!, b = p[1]!;
    return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31) || (a == 100 && b >= 64 && b <= 127);
  }

  OutboundProxy? proxyForServer(ServerConfig s) => s.effectiveDirectOnly || _bypass(s.endpoint.host) ? null : proxyFor(media: true);

  // ---------- Emby ----------
  String _keyFor(ServerConfig? s) {
    if (s == null) return '';
    final p = proxyForServer(s);
    return '${s.id}|${s.endpoint.baseUrl}|${s.accessToken}|${s.userId}|${s.trustAllCerts}|${p?.url}';
  }

  void _dropClient() {
    _client?.close();
    _client = null;
    _clientKey = null;
  }

  EmbyClient? get client {
    final s = servers.active;
    if (s == null || !s.isLoggedIn) return null;
    final k = _keyFor(s);
    if (_client == null || _clientKey != k) {
      _client?.close();
      _client = EmbyClient(server: s, deviceId: servers.deviceId, appVersion: appVersion, proxy: proxyForServer(s));
      _clientKey = k;
    }
    return _client;
  }

  EmbyClient clientFor(ServerConfig s) => EmbyClient(server: s, deviceId: servers.deviceId, appVersion: appVersion, proxy: proxyForServer(s));

  /// Probes public info, logs in and stores the session. Returns the updated config.
  Future<ServerConfig> login(ServerConfig s) async {
    final c = clientFor(s.copyWith(clearSession: true));
    try {
      PublicSystemInfo info;
      try {
        info = await c.publicInfo();
      } on EmbyException catch (e) {
        if (c.type != ServerType.emby || e.status != 404) rethrow;
        final probe = clientFor(s.copyWith(clearSession: true, serverType: ServerType.jellyfin));
        try {
          info = await probe.publicInfo();
        } finally {
          probe.close();
        }
      }
      final type = info.isJellyfin ? ServerType.jellyfin : ServerType.emby;
      final typed = EmbyClient(
        server: s.copyWith(clearSession: true, serverType: type),
        deviceId: servers.deviceId,
        appVersion: appVersion,
        proxy: proxyForServer(s),
      );
      try {
        final auth = await typed.authenticate(s.username, s.password);
        final next = s.copyWith(
          userId: auth.userId,
          accessToken: auth.accessToken,
          isVerified: true,
          lastLoginTime: DateTime.now().millisecondsSinceEpoch,
          serverType: type,
          alias: s.alias.trim().isEmpty ? info.serverName : s.alias,
        );
        await servers.upsert(next);
        return next;
      } finally {
        typed.close();
      }
    } finally {
      c.close();
    }
  }

  Future<void> logout(ServerConfig s) async {
    final c = clientFor(s);
    try {
      await c.logout();
    } catch (_) {
    } finally {
      c.close();
    }
    await servers.upsert(s.copyWith(clearSession: true));
  }

  Future<void> switchServer(String id) async {
    await servers.setActive(id);
    homeCache.clear();
  }

  Future<void> switchRoute(ServerConfig s, String? routeId) async {
    await servers.upsert(s.copyWith(activeBackupRouteId: routeId));
    homeCache.clear();
  }

  final _lastUnauthorized = <String, DateTime>{};
  void _onUnauthorized(ServerConfig s) {
    final t = _lastUnauthorized[s.id];
    if (t != null && DateTime.now().difference(t).inSeconds < 10) return;
    _lastUnauthorized[s.id] = DateTime.now();
    toast('「${s.title}」登录已失效，请在服务器列表重新登录', error: true);
  }

  /// Lightweight in-memory cache for the home screen, keyed by server id.
  final homeCache = <String, Object>{};
  MediaItem? preloadedEpisode;
  String? preloadServer;

  // ---------- danmaku ----------
  List<DanmakuSource> get danmakuSources {
    final raw = settings.blob<List>('danmaku.sources');
    if (raw == null) return [];
    return raw.whereType<Map>().map((m) => DanmakuSource.fromJson(m.cast())).toList();
  }

  Future<void> setDanmakuSources(List<DanmakuSource> list) async {
    await settings.setBlob('danmaku.sources', [for (final s in list.take(maxDanmakuSources)) s.toJson()]);
    _notify();
  }

  DanmakuApi danmakuApi(DanmakuSource s) => DanmakuApi(s, appId: settings.s('dm.dandanAppId'), appSecret: settings.s('dm.dandanAppSecret'), proxy: _bypass(s.host) ? null : proxyFor(media: false));

  // ---------- backup ----------
  Map<String, dynamic> exportBackup({bool secrets = false}) => {
    'app': 'chaichai-tv',
    'version': 1,
    'exportedAt': DateTime.now().toIso8601String(),
    if (settings.b('webdav.syncSettings')) 'settings': settings.export(secrets: secrets),
    if (settings.b('webdav.syncServers')) 'servers': servers.export(secrets: secrets),
    'danmakuSources': [for (final s in danmakuSources) s.toJson()],
    'memory': memory.exportAll(),
  };

  Future<void> importBackup(Map<String, dynamic> m) async {
    if (m['app'] != 'chaichai-tv') throw const FormatException('不是柴柴TV 的备份文件');
    if (m['settings'] is Map) await settings.import((m['settings'] as Map).cast());
    if (m['servers'] is List) await servers.import(m['servers'] as List);
    if (m['danmakuSources'] is List) {
      await setDanmakuSources((m['danmakuSources'] as List).whereType<Map>().map((e) => DanmakuSource.fromJson(e.cast())).toList());
    }
    if (m['memory'] is Map) await memory.importAll((m['memory'] as Map).cast());
  }

  String exportBackupJson({bool secrets = false}) => const JsonEncoder.withIndent('  ').convert(exportBackup(secrets: secrets));

  @override
  void dispose() {
    _disposed = true;
    _dropClient();
    settings.removeListener(_onSettings);
    servers.removeListener(_onServers);
    _unauthorized?.cancel();
    toasts.dispose();
    super.dispose();
  }
}

/// Defers creating flutter_secure_storage until first use (tests inject MemorySecretBox).
class _LazySecure implements SecretBox {
  const _LazySecure();
  static final _b = SecureSecretBox();
  @override
  Future<String?> read(String key) => _b.read(key);
  @override
  Future<void> write(String key, String value) => _b.write(key, value);
  @override
  Future<void> delete(String key) => _b.delete(key);
}

/// Convenience used across pages.
extension ItemImages on EmbyClient {
  String? poster(MediaItem i, {int width = 360}) {
    if (i.imageTags['Primary'] != null) return imageUrl(i.id, 'Primary', tag: i.imageTags['Primary'], maxWidth: width);
    if (i.isEpisode && i.seriesId != null && i.seriesPrimaryImageTag != null) {
      return imageUrl(i.seriesId!, 'Primary', tag: i.seriesPrimaryImageTag, maxWidth: width);
    }
    return null;
  }

  String? thumb(MediaItem i, {int width = 480}) {
    if (i.imageTags['Thumb'] != null) return imageUrl(i.id, 'Thumb', tag: i.imageTags['Thumb'], maxWidth: width);
    if (i.parentThumbItemId != null && i.parentThumbImageTag != null) return imageUrl(i.parentThumbItemId!, 'Thumb', tag: i.parentThumbImageTag, maxWidth: width);
    if (i.backdropImageTags.isNotEmpty) return imageUrl(i.id, 'Backdrop', tag: i.backdropImageTags.first, maxWidth: width);
    if (i.isEpisode && i.imageTags['Primary'] != null) return imageUrl(i.id, 'Primary', tag: i.imageTags['Primary'], maxWidth: width);
    return backdrop(i, width: width);
  }

  String? backdrop(MediaItem i, {int width = 1280}) {
    if (i.backdropImageTags.isNotEmpty) return imageUrl(i.id, 'Backdrop', tag: i.backdropImageTags.first, maxWidth: width);
    if (i.parentBackdropItemId != null && i.parentBackdropImageTags.isNotEmpty) {
      return imageUrl(i.parentBackdropItemId!, 'Backdrop', tag: i.parentBackdropImageTags.first, maxWidth: width);
    }
    return null;
  }

  String? logo(MediaItem i, {int width = 500}) {
    if (i.imageTags['Logo'] != null) return imageUrl(i.id, 'Logo', tag: i.imageTags['Logo'], maxWidth: width);
    if (i.parentLogoItemId != null && i.parentLogoImageTag != null) return imageUrl(i.parentLogoItemId!, 'Logo', tag: i.parentLogoImageTag, maxWidth: width);
    return null;
  }
}
