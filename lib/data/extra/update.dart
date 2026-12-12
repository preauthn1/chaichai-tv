import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show DioException;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../emby/emby_client.dart';

class UpdateInfo {
  UpdateInfo({required this.build, required this.version, required this.commit, required this.notes, required this.apkUrl, required this.sha256, required this.size});
  final int build;
  final String version, commit, notes;
  final String? apkUrl, sha256;
  final int size;

  String get label => '$version（构建 $build）';
}

/// Parses the `version.json` manifest CI publishes next to the APKs:
/// `{"versionCode": 31, "versionName": "0.1.0", "commit": "…", "notes": "…",
///   "apks": {"arm64-v8a": {"name": "…apk", "sha256": "…", "size": 1}}}`.
/// Returns null when the manifest is not newer than [currentBuild].
@visibleForTesting
UpdateInfo? parseUpdateManifest(Object? json, {required String baseUrl, required String abi, required int currentBuild}) {
  if (json is! Map) throw const FormatException('更新清单格式错误');
  final build = (json['versionCode'] as num?)?.toInt() ?? 0;
  if (build <= currentBuild) return null;
  final apks = json['apks'] is Map ? json['apks'] as Map : const {};
  final a = apks[abi] is Map ? apks[abi] as Map : null;
  final name = a?['name'] as String?;
  final sha = (a?['sha256'] as String?)?.toLowerCase();
  // Only a plain file name inside the same release, never a URL taken from the manifest.
  final ok = name != null && RegExp(r'^[\w.-]+\.apk$').hasMatch(name) && sha != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(sha);
  return UpdateInfo(
    build: build,
    version: '${json['versionName'] ?? ''}',
    commit: '${json['commit'] ?? ''}',
    notes: '${json['notes'] ?? ''}'.trim(),
    apkUrl: ok ? '$baseUrl/$name' : null,
    sha256: ok ? sha : null,
    size: (a?['size'] as num?)?.toInt() ?? 0,
  );
}

/// In-app update. CI publishes every build to a `rolling` pre-release (and tagged builds to a
/// normal release) together with `version.json`. The app compares build numbers, downloads
/// the APK for its ABI through its own network path, checks the SHA-256 and hands it to the
/// system installer. Every APK is signed with the same fixed key, so Android installs it over
/// the current version and keeps all settings and logins.
class UpdateService {
  UpdateService(this.app);
  final AppState app;
  final available = ValueNotifier<UpdateInfo?>(null);
  final progress = ValueNotifier<double?>(null);
  final status = ValueNotifier<String?>(null);
  CancelableDownload? _dl;

  String _base() {
    final repo = app.settings.s('update.repo').trim();
    if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo)) throw Exception('更新源仓库格式应为 owner/repo');
    return app.settings.s('update.channel') == 'stable' ? 'https://github.com/$repo/releases/latest/download' : 'https://github.com/$repo/releases/download/rolling';
  }

  Future<UpdateInfo?> check({bool silent = false}) async {
    final base = _base();
    final d = buildDio(trustAll: false, proxy: app.proxyFor(media: false), receive: const Duration(seconds: 20));
    try {
      final r = await d.get<String>(
        '$base/version.json',
        queryParameters: {'t': DateTime.now().millisecondsSinceEpoch},
        options: Options(responseType: ResponseType.plain),
      );
      final code = r.statusCode ?? 0;
      if (code == 404) throw Exception('该更新通道还没有发布版本');
      if (code != 200) throw Exception('检查更新失败：HTTP $code');
      var abi = 'arm64-v8a';
      try {
        abi = await systemChannel.invokeMethod<String>('abi') ?? abi;
      } catch (_) {}
      return available.value = parseUpdateManifest(jsonDecode(r.data ?? ''), baseUrl: base, abi: abi, currentBuild: app.appBuild);
    } on DioException catch (e) {
      throw Exception('检查更新失败：${e.message ?? e.type.name}');
    } finally {
      d.close(force: true);
    }
  }

  bool get busy => _dl != null;

  /// Downloads, verifies and opens the system installer. Returns a message for the user.
  Future<String> downloadAndInstall(UpdateInfo u) async {
    if (u.apkUrl == null || u.sha256 == null) throw Exception('此版本没有适用于本机的安装包');
    if (_dl != null) return '正在下载';
    final token = CancelToken();
    _dl = CancelableDownload(token);
    final d = buildDio(trustAll: false, proxy: app.proxyFor(media: false), receive: const Duration(minutes: 2));
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
      await dir.create(recursive: true);
      final f = File('${dir.path}/update.apk');
      final part = File('${dir.path}/update.apk.part');
      progress.value = 0;
      status.value = '正在下载 ${u.label}';
      await d.download(
        u.apkUrl!,
        part.path,
        options: Options(validateStatus: (s) => s == 200),
        cancelToken: token,
        onReceiveProgress: (a, b) {
          final total = b > 0 ? b : u.size;
          progress.value = total > 0 ? a / total : 0;
        },
      );
      status.value = '正在校验安装包';
      final digest = await sha256.bind(part.openRead()).first;
      if ('$digest' != u.sha256) {
        await part.delete().catchError((_) => part);
        throw Exception('安装包校验失败（下载不完整或被篡改），请重试');
      }
      if (await f.exists()) await f.delete();
      await part.rename(f.path);
      progress.value = 1;
      final r = await systemChannel.invokeMethod<String>('installApk', {'path': f.path});
      final msg = r == 'permission' ? '请在打开的页面允许「柴柴TV」安装应用，返回后会自动打开安装界面' : '已打开系统安装界面，选择「安装/更新」即可（设置和登录都会保留）';
      status.value = msg;
      return msg;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) return status.value = '已取消下载';
      status.value = null;
      throw Exception('下载失败：${e.message ?? e.type.name}');
    } catch (_) {
      status.value = null;
      rethrow;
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
