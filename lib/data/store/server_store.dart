import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../emby/server_config.dart';
import 'settings.dart';

class SecureSecretBox implements SecretBox {
  const SecureSecretBox();
  static const _s = FlutterSecureStorage();
  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

/// Persists the server list. Server metadata goes to prefs; password/accessToken/userId
/// go to secure storage keyed by server id.
class ServerStore extends ChangeNotifier {
  ServerStore(this._settings, this._secrets);
  final Settings _settings;
  final SecretBox _secrets;

  List<ServerConfig> _servers = [];
  String? _activeId;
  late String deviceId;

  List<ServerConfig> get servers => List.unmodifiable(_servers);
  ServerConfig? get active => _servers.where((s) => s.id == _activeId).firstOrNull;
  String? get activeId => _activeId;

  Future<void> load() async {
    final prefs = _settings.prefs;
    deviceId = prefs.getString('device.id') ?? const Uuid().v4().replaceAll('-', '');
    await prefs.setString('device.id', deviceId);
    final raw = prefs.getString('servers.v1');
    final list = raw == null ? <ServerConfig>[] : ServerConfig.listFromJson(raw);
    final out = <ServerConfig>[];
    for (final s in list) {
      final sec = await _secrets.read('server.${s.id}');
      Map<String, dynamic> m = {};
      if (sec != null) {
        try {
          m = (jsonDecode(sec) as Map).cast();
        } catch (_) {}
      }
      out.add(s.copyWith(password: m['password'] as String? ?? '', userId: m['userId'] as String?, accessToken: m['accessToken'] as String?));
    }
    _servers = out;
    _activeId = prefs.getString('servers.active');
    if (active == null && _servers.isNotEmpty) _activeId = _servers.first.id;
    notifyListeners();
  }

  Future<void> _persist() async {
    await _settings.prefs.setString('servers.v1', jsonEncode([for (final s in _servers) s.toJson(withSecrets: false)]));
    if (_activeId != null) {
      await _settings.prefs.setString('servers.active', _activeId!);
    } else {
      await _settings.prefs.remove('servers.active');
    }
    notifyListeners();
  }

  Future<void> _persistSecrets(ServerConfig s) => _secrets.write('server.${s.id}', jsonEncode({'password': s.password, 'userId': s.userId, 'accessToken': s.accessToken}));

  Future<void> _pending = Future.value();
  Future<void> _write(Future<void> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.catchError((_) {});
    return result;
  }

  Future<void> upsert(ServerConfig s) => _write(() async {
    await _upsert(s);
  });

  Future<void> _upsert(ServerConfig s) async {
    await _persistSecrets(s);
    final i = _servers.indexWhere((e) => e.id == s.id);
    if (i < 0) {
      _servers.add(s);
    } else {
      _servers[i] = s;
    }
    _activeId ??= s.id;
    await _persist();
  }

  Future<void> remove(String id) => _write(() async {
    await _secrets.delete('server.$id');
    await _settings.setBlob('home.snapshot.$id', null);
    _servers.removeWhere((s) => s.id == id);
    if (_activeId == id) _activeId = _servers.firstOrNull?.id;
    await _persist();
  });

  Future<void> move(String id, int delta) => _write(() async {
    final i = _servers.indexWhere((s) => s.id == id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= _servers.length) return;
    final s = _servers.removeAt(i);
    _servers.insert(j, s);
    await _persist();
  });

  Future<void> setActive(String id) => _write(() async {
    if (_servers.any((s) => s.id == id)) {
      _activeId = id;
      await _persist();
    }
  });

  ServerConfig? byId(String id) => _servers.where((s) => s.id == id).firstOrNull;

  List<Map<String, dynamic>> export({bool secrets = false}) => [for (final s in _servers) s.toJson(withSecrets: secrets)];

  Future<void> import(List<dynamic> list) => _write(() async {
    for (final raw in list.whereType<Map>()) {
      final data = raw.cast<String, dynamic>();
      var server = ServerConfig.fromJson(data);
      final existing = byId(server.id);
      final sameAccount =
          existing != null && existing.username == server.username && existing.primaryEndpoint.display == server.primaryEndpoint.display && existing.endpoint.display == server.endpoint.display;
      if (sameAccount && !data.containsKey('password') && !data.containsKey('userId') && !data.containsKey('accessToken')) {
        server = server.copyWith(password: existing.password, userId: existing.userId, accessToken: existing.accessToken, isVerified: existing.isVerified);
      }
      await _upsert(server);
    }
  });
}
