import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../emby/emby_client.dart';

class UpdateInfo {
  UpdateInfo(this.version, this.notes, this.apkUrl, this.size, this.htmlUrl);
  final String version, notes, htmlUrl;
  final String? apkUrl;
  final int size;
}

/// Checks GitHub Releases of the configured repo, downloads the APK for this ABI and
/// hands it to the system package installer (REQUEST_INSTALL_PACKAGES).
class UpdateService {
  UpdateService(this.app);
  final AppState app;
  final available = ValueNotifier<UpdateInfo?>(null);
  final progress = ValueNotifier<double?>(null);
  CancelableDownload? _dl;

  static int _cmp(String a, String b) {
    List<int> p(String v) => v.replaceFirst(RegExp(r'^v'), '').split(RegExp(r'[.+-]')).map((e) => int.tryParse(e) ?? 0).toList();
    final x = p(a), y = p(b);
    for (var i = 0; i < 4; i++) {
      final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
      if (d != 0) return d;
    }
    return 0;
  }

  Future<UpdateInfo?> check({bool silent = false}) async {
    final repo = app.settings.s('update.repo').trim();
    if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo)) throw Exception('更新源仓库格式应为 owner/repo');
    final pre = app.settings.s('update.channel') == 'pre';
    final d = buildDio(trustAll: false, proxy: app.proxyFor(media: false), receive: const Duration(seconds: 15));
    try {
      final r = await d.get('https://api.github.com/repos/$repo/releases?per_page=10', options: Options(headers: {'Accept': 'application/vnd.github+json'}));
      if ((r.statusCode ?? 0) != 200) throw Exception('检查更新失败：${r.statusCode}');
      final list = (r.data as List).whereType<Map>().where((e) => e['draft'] != true && (pre || e['prerelease'] != true)).toList();
      if (list.isEmpty) return available.value = null;
      final rel = list.first;
      final tag = '${rel['tag_name']}';
      if (_cmp(tag, app.appVersion) <= 0) return available.value = null;
      String abi = 'arm64-v8a';
      try {
        abi = await systemChannel.invokeMethod<String>('abi') ?? abi;
      } catch (_) {}
      final assets = ((rel['assets'] as List?) ?? const []).whereType<Map>().where((a) => '${a['name']}'.endsWith('.apk')).toList();
      final asset = assets.where((a) => '${a['name']}'.contains(abi)).firstOrNull ?? assets.where((a) => '${a['name']}'.contains('universal')).firstOrNull;
      return available.value = UpdateInfo(tag, '${rel['body'] ?? ''}', asset?['browser_download_url'] as String?, (asset?['size'] as num?)?.toInt() ?? 0, '${rel['html_url']}');
    } finally {
      d.close(force: true);
    }
  }

  Future<void> downloadAndInstall(UpdateInfo u) async {
    if (u.apkUrl == null) throw Exception('此版本没有适用的 APK');
    if (_dl != null) return;
    final token = CancelToken();
    _dl = CancelableDownload(token);
    final d = buildDio(trustAll: false, proxy: app.proxyFor(media: false), receive: const Duration(minutes: 10));
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
      await dir.create(recursive: true);
      final f = File('${dir.path}/update.apk');
      progress.value = 0;
      await d.download(
        u.apkUrl!,
        f.path,
        options: Options(validateStatus: (status) => status == 200),
        cancelToken: token,
        onReceiveProgress: (a, b) => progress.value = b > 0 ? a / b : 0,
      );
      progress.value = 1;
      await systemChannel.invokeMethod('installApk', {'path': f.path});
    } finally {
      d.close(force: true);
      _dl = null;
      progress.value = null;
    }
  }

  void cancel() => _dl?.token.cancel();
}

class CancelableDownload {
  CancelableDownload(this.token);
  final CancelToken token;
}
