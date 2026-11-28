import 'dart:convert';
import 'dart:typed_data';

import 'package:webdav_client/webdav_client.dart' as wd;

import '../../app/app_state.dart';

import 'package:dio/io.dart';

import '../emby/emby_client.dart';

/// WebDAV backup / restore of settings, servers, danmaku sources and memories.
class WebDavSync {
  WebDavSync(this.app);
  final AppState app;

  wd.Client _client() {
    final s = app.settings;
    final url = s.s('webdav.url').trim();
    if (url.isEmpty) throw Exception('请先填写 WebDAV 地址');
    final c = wd.newClient(url, user: s.s('webdav.username'), password: s.s('webdav.password'));
    c.c.httpClientAdapter = IOHttpClientAdapter(createHttpClient: () => appHttpClient(trustAll: false, proxy: app.proxyForHost(Uri.parse(url).host, media: false)));
    c.setConnectTimeout(15000);
    c.setSendTimeout(30000);
    c.setReceiveTimeout(30000);
    return c;
  }

  String get _dir {
    final d = app.settings.s('webdav.dir').trim().replaceAll(RegExp(r'^/+|/+$'), '');
    return d.isEmpty ? '/chaichai-tv' : '/$d';
  }

  String get _file => '$_dir/backup.json';

  Future<void> test() async {
    final c = _client();
    try {
      await c.ping();
    } finally {
      c.c.close();
    }
  }

  Future<String> backup() async {
    final c = _client();
    try {
      await c.mkdirAll(_dir);
      final json = app.exportBackupJson(secrets: app.settings.b('webdav.includeSecrets'));
      await c.write(_file, Uint8List.fromList(utf8.encode(json)));
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      await c.write('$_dir/backup-$stamp.json', Uint8List.fromList(utf8.encode(json)));
      await app.settings.setBlob('webdav.last', {'at': DateTime.now().toIso8601String(), 'op': 'backup'});
      return _file;
    } finally {
      c.c.close();
    }
  }

  /// Returns a summary of what the remote backup contains, without applying it.
  Future<Map<String, dynamic>> peek() async {
    final c = _client();
    final List<int> bytes;
    try {
      bytes = await c.read(_file);
    } finally {
      c.c.close();
    }
    final m = (jsonDecode(utf8.decode(bytes)) as Map).cast<String, dynamic>();
    return {'exportedAt': m['exportedAt'], 'servers': (m['servers'] as List?)?.length ?? 0, 'settings': (m['settings'] as Map?)?.length ?? 0, 'raw': m};
  }

  Future<void> restore() async {
    final p = await peek();
    await app.importBackup((p['raw'] as Map).cast());
    await app.settings.setBlob('webdav.last', {'at': DateTime.now().toIso8601String(), 'op': 'restore'});
  }
}
