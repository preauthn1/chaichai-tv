import 'dart:convert';

import 'package:uuid/uuid.dart';

enum ServerType { emby, jellyfin }

/// Normalised (protocol, host, port, path) as produced by the reference app's
/// `normalizeServerEndpoint`: accepts "host", "host:port", "http(s)://host[:port]/path".
class Endpoint {
  const Endpoint(this.protocol, this.host, this.port, this.path);
  final String protocol, host, path;
  final int port;

  static int defaultPort(String protocol) => protocol == 'https' ? 443 : 80;
  static String _proto(String? p) => (p ?? '').toLowerCase() == 'https' ? 'https' : 'http';
  static String _path(String? p) => (p ?? '').trim().replaceAll(RegExp(r'^/+|/+$'), '');

  static Endpoint normalize(String protocol, String host, int port, String path) {
    var proto = _proto(protocol);
    var p = _path(path);
    final h = host.trim().replaceAll(RegExp(r'/+$'), '');
    final hasScheme = RegExp(r'^https?://', caseSensitive: false).hasMatch(h);
    if (h.isEmpty) return Endpoint(proto, '', port, p);
    final bareIpv6 = !hasScheme && !h.startsWith('[') && ':'.allMatches(h).length > 1 && !h.contains('/');
    final uri = Uri.tryParse(hasScheme ? h : '$proto://${bareIpv6 ? '[$h]' : h}');
    if (uri != null && uri.host.isNotEmpty) {
      final up = _path(uri.path);
      final scheme = _proto(uri.scheme);
      var outPort = port;
      if (uri.hasPort || !bareIpv6 && RegExp(r':\d+$').hasMatch(h.split('://').last.split('/').first)) {
        outPort = uri.port;
      } else if (hasScheme) {
        outPort = defaultPort(scheme);
      }
      return Endpoint(scheme, uri.host, outPort, up.isNotEmpty ? up : p);
    }
    if (h.toLowerCase().startsWith('https://')) proto = 'https';
    final rest = h.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    final hostPart = rest.split('/').first.trim();
    final after = rest.contains('/') ? rest.substring(rest.indexOf('/') + 1) : '';
    if (after.trim().isNotEmpty) p = _path(after);
    if (':'.allMatches(hostPart).length == 1) {
      final hp = hostPart.split(':');
      final n = int.tryParse(hp[1]);
      if (hp[0].isNotEmpty && n != null) return Endpoint(proto, hp[0], n, p);
    }
    return Endpoint(proto, hostPart, hasScheme ? defaultPort(proto) : port, p);
  }

  String get pathSuffix => path.isEmpty ? '' : '/$path';
  String get display => '$protocol://${host.contains(':') ? '[$host]' : host}:$port$pathSuffix';
  String get baseUrl => '$display/';
}

/// Alternate address for the same server ("备用线路").
class BackupRoute {
  BackupRoute({String? id, required this.alias, required this.protocol, required this.host, required this.port, this.path = '', this.directOnly = false}) : id = id ?? const Uuid().v4();
  final String id, alias, protocol, host, path;
  final int port;
  final bool directOnly;

  Endpoint get endpoint => Endpoint(protocol, host, port, path);

  Map<String, dynamic> toJson() => {'id': id, 'alias': alias, 'protocol': protocol, 'host': host, 'port': port, 'path': path, 'directOnly': directOnly};
  factory BackupRoute.fromJson(Map<String, dynamic> j) {
    final e = Endpoint.normalize('${j['protocol'] ?? 'http'}', '${j['host'] ?? ''}', (j['port'] as num?)?.toInt() ?? 8096, '${j['path'] ?? ''}');
    return BackupRoute(id: j['id'] as String?, alias: '${j['alias'] ?? '备用线路'}', protocol: e.protocol, host: e.host, port: e.port, path: e.path, directOnly: j['directOnly'] == true);
  }
}

/// A configured media server. Secrets (password, accessToken) live in secure storage and
/// are attached at runtime; [toJson] for export deliberately omits them unless asked.
class ServerConfig {
  ServerConfig({
    String? id,
    required this.alias,
    required this.protocol,
    required this.host,
    required this.port,
    this.path = '',
    this.username = '',
    this.password = '',
    this.userId,
    this.accessToken,
    this.lastLoginTime = 0,
    this.isVerified = false,
    this.directOnly = false,
    this.enableStrmDirectPlay = false,
    this.useEmbyPrefix = true,
    this.trustAllCerts = false,
    this.backupRoutes = const [],
    this.activeBackupRouteId,
    this.iconUrl,
    this.note,
    this.lastPlaybackAccessTime = 0,
    this.serverType,
  }) : id = id ?? const Uuid().v4();

  final String id, alias, protocol, host, path, username, password;
  final int port;
  final String? userId, accessToken, activeBackupRouteId, iconUrl, note;
  final int lastLoginTime, lastPlaybackAccessTime;
  final bool isVerified, directOnly, enableStrmDirectPlay, useEmbyPrefix, trustAllCerts;
  final List<BackupRoute> backupRoutes;
  final ServerType? serverType;

  Endpoint get primaryEndpoint => Endpoint(protocol, host, port, path);
  BackupRoute? get activeRoute => backupRoutes.where((r) => r.id == activeBackupRouteId).firstOrNull;
  Endpoint get endpoint => activeRoute?.endpoint ?? primaryEndpoint;
  bool get effectiveDirectOnly => activeRoute?.directOnly ?? directOnly;
  String get displayAddress => endpoint.display;
  bool get isLoggedIn => (accessToken ?? '').isNotEmpty && (userId ?? '').isNotEmpty;
  String get title => alias.trim().isEmpty ? host : alias;

  ServerConfig copyWith({
    String? alias,
    String? protocol,
    String? host,
    int? port,
    String? path,
    String? username,
    String? password,
    String? userId,
    String? accessToken,
    int? lastLoginTime,
    bool? isVerified,
    bool? directOnly,
    bool? enableStrmDirectPlay,
    bool? trustAllCerts,
    List<BackupRoute>? backupRoutes,
    Object? activeBackupRouteId = _keep,
    Object? iconUrl = _keep,
    String? note,
    int? lastPlaybackAccessTime,
    ServerType? serverType,
    bool clearSession = false,
  }) => ServerConfig(
    id: id,
    alias: alias ?? this.alias,
    protocol: protocol ?? this.protocol,
    host: host ?? this.host,
    port: port ?? this.port,
    path: path ?? this.path,
    username: username ?? this.username,
    password: password ?? this.password,
    userId: clearSession ? null : (userId ?? this.userId),
    accessToken: clearSession ? null : (accessToken ?? this.accessToken),
    lastLoginTime: lastLoginTime ?? this.lastLoginTime,
    isVerified: clearSession ? false : (isVerified ?? this.isVerified),
    directOnly: directOnly ?? this.directOnly,
    enableStrmDirectPlay: enableStrmDirectPlay ?? this.enableStrmDirectPlay,
    useEmbyPrefix: useEmbyPrefix,
    trustAllCerts: trustAllCerts ?? this.trustAllCerts,
    backupRoutes: backupRoutes ?? this.backupRoutes,
    activeBackupRouteId: identical(activeBackupRouteId, _keep) ? this.activeBackupRouteId : activeBackupRouteId as String?,
    iconUrl: identical(iconUrl, _keep) ? this.iconUrl : iconUrl as String?,
    note: note ?? this.note,
    lastPlaybackAccessTime: lastPlaybackAccessTime ?? this.lastPlaybackAccessTime,
    serverType: serverType ?? this.serverType,
  );

  Map<String, dynamic> toJson({bool withSecrets = true}) => {
    'id': id,
    'alias': alias,
    'protocol': protocol,
    'host': host,
    'port': port,
    'path': path,
    'username': username,
    if (withSecrets) 'password': password,
    if (withSecrets) 'userId': userId,
    if (withSecrets) 'accessToken': accessToken,
    'lastLoginTime': lastLoginTime,
    'isVerified': withSecrets && isVerified,
    'directOnly': directOnly,
    'enableStrmDirectPlay': enableStrmDirectPlay,
    'trustAllCerts': trustAllCerts,
    'backupRoutes': backupRoutes.map((r) => r.toJson()).toList(),
    'activeBackupRouteId': activeBackupRouteId,
    'iconUrl': iconUrl,
    'note': note,
    'lastPlaybackAccessTime': lastPlaybackAccessTime,
    'serverType': serverType?.name,
  };

  factory ServerConfig.fromJson(Map<String, dynamic> j) {
    final e = Endpoint.normalize('${j['protocol'] ?? 'http'}', '${j['host'] ?? ''}', (j['port'] as num?)?.toInt() ?? 8096, '${j['path'] ?? ''}');
    return ServerConfig(
      id: j['id'] as String?,
      alias: '${j['alias'] ?? ''}',
      protocol: e.protocol,
      host: e.host,
      port: e.port,
      path: e.path,
      username: '${j['username'] ?? ''}',
      password: '${j['password'] ?? ''}',
      userId: j['userId'] as String?,
      accessToken: j['accessToken'] as String?,
      lastLoginTime: (j['lastLoginTime'] as num?)?.toInt() ?? 0,
      isVerified: j['isVerified'] == true,
      directOnly: j['directOnly'] == true,
      enableStrmDirectPlay: j['enableStrmDirectPlay'] == true,
      trustAllCerts: j['trustAllCerts'] == true,
      backupRoutes: (j['backupRoutes'] as List?)?.whereType<Map>().map((m) => BackupRoute.fromJson(m.cast())).toList() ?? const [],
      activeBackupRouteId: j['activeBackupRouteId'] as String?,
      iconUrl: j['iconUrl'] as String?,
      note: j['note'] as String?,
      lastPlaybackAccessTime: (j['lastPlaybackAccessTime'] as num?)?.toInt() ?? 0,
      serverType: ServerType.values.where((t) => t.name == j['serverType']).firstOrNull,
    );
  }

  static List<ServerConfig> listFromJson(String s) {
    try {
      final v = jsonDecode(s);
      if (v is List) return v.whereType<Map>().map((m) => ServerConfig.fromJson(m.cast())).toList();
    } catch (_) {}
    return [];
  }
}

const _keep = Object();
