import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/app_state.dart';
import '../emby/emby_client.dart';

/// One icon from a library JSON (`{"name","description","icons":[{"name","url"}]}`, the
/// format shared by Fileball / Forward / Quantumult icon sets).
class IconEntry {
  const IconEntry(this.name, this.url);
  final String name, url;
}

class IconLibrary {
  const IconLibrary({required this.url, required this.name, required this.description, required this.icons});
  final String url, name, description;
  final List<IconEntry> icons;

  static const maxIcons = 6000;

  /// Parses the common formats; tolerates a bare list and `img`/`image` keys.
  factory IconLibrary.parse(String url, Object? json, {String fallbackName = '图标库'}) {
    final Map<String, dynamic> m = json is Map ? json.cast<String, dynamic>() : {'icons': json};
    final raw = m['icons'] ?? m['data'] ?? m['list'];
    if (raw is! List) throw const FormatException('不是图标库 JSON（缺少 icons 列表）');
    final seen = <String>{};
    final icons = <IconEntry>[];
    for (final e in raw) {
      if (icons.length >= maxIcons) break;
      if (e is! Map) continue;
      final u = '${e['url'] ?? e['img'] ?? e['image'] ?? ''}'.trim();
      final uri = Uri.tryParse(u);
      if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) continue;
      if (!seen.add(u)) continue;
      final n = '${e['name'] ?? e['title'] ?? ''}'.trim();
      icons.add(IconEntry(n.isEmpty ? (uri.pathSegments.lastOrNull ?? u) : n, u));
    }
    if (icons.isEmpty) throw const FormatException('图标库里没有可用的图标');
    final name = '${m['name'] ?? ''}'.trim();
    return IconLibrary(url: url, name: name.isEmpty ? fallbackName : name, description: '${m['description'] ?? ''}'.trim(), icons: icons);
  }

  List<IconEntry> filter(String q) {
    final t = q.trim().toLowerCase();
    if (t.isEmpty) return icons;
    return [
      for (final i in icons)
        if (i.name.toLowerCase().contains(t)) i,
    ];
  }
}

/// A library the user can pick from: built-in suggestions plus their own URLs.
class IconSource {
  const IconSource(this.url, this.title, {this.note, this.builtin = false});
  final String url, title;
  final String? note;
  final bool builtin;
}

/// Popular community icon sets. Only links are shipped; icons load from their authors' hosts.
const builtinIconSources = <IconSource>[
  IconSource('https://icon.ouo.xwx.me/TFEL-Emby.json', 'TFEL', builtin: true),
  IconSource('https://raw.githubusercontent.com/lige47/QuanX-icon-rule/refs/heads/main/lige-emby-icon.json', '离歌', builtin: true),
  IconSource('https://raw.githubusercontent.com/ginibond/ginibond/main/Icons/collection/tubiao.json', 'Gini', note: '全部', builtin: true),
  IconSource('https://raw.githubusercontent.com/ginibond/ginibond/main/Icons/Forward/tubiao.json', 'Gini', note: '透明', builtin: true),
  IconSource('https://raw.githubusercontent.com/sooyaaabo/IconLibrary/main/Emby-Icon.json', '恩秀', builtin: true),
  IconSource('https://raw.githubusercontent.com/baiitang/Sakura/main/Fileball/Yuan/tubiao.json', '白糖', note: '圆形', builtin: true),
  IconSource('https://raw.githubusercontent.com/baiitang/Sakura/main/Fileball/Fang/tubiao.json', '白糖', note: '方形', builtin: true),
  IconSource('https://raw.githubusercontent.com/baiitang/Sakura/main/Fileball/Toun/Fwicon/tubiao.json', '白糖', note: '透明 180×180', builtin: true),
  IconSource('https://github.com/ftufkc/emby-icon/raw/refs/heads/main/emby-icon.json', '青梅', builtin: true),
  IconSource('https://a77151f7bcfe4e698aeb62c5e525804d.sg2.agentos-app.run/eplayerx.json', '徽章', note: 'EplayerX / CapyPlayer', builtin: true),
];

/// Loads icon libraries through the app's own network route and caches them on disk.
class IconLibraryService {
  IconLibraryService(this.app);
  final AppState app;

  static const settingKey = 'icons.libraries';
  static const _maxBytes = 4 * 1024 * 1024;
  static const _ttl = Duration(hours: 12);
  final _memory = <String, IconLibrary>{};

  /// Built-ins first, then the user's own URLs (one per line in the setting).
  List<IconSource> get sources {
    final custom = <IconSource>[];
    final known = {for (final s in builtinIconSources) s.url};
    for (final line in app.settings.s(settingKey).split(RegExp(r'[\r\n]+'))) {
      final u = line.trim();
      if (!isValidUrl(u) || !known.add(u)) continue;
      final uri = Uri.parse(u);
      custom.add(IconSource(u, uri.host, note: '自定义'));
    }
    return [...builtinIconSources, ...custom];
  }

  static bool isValidUrl(String u) {
    final uri = Uri.tryParse(u.trim());
    return uri != null && (uri.isScheme('http') || uri.isScheme('https')) && uri.host.isNotEmpty;
  }

  Future<File> _cacheFile(String url) async {
    final dir = Directory('${(await getApplicationCacheDirectory()).path}/icon-libraries');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/${sha1.convert(utf8.encode(url))}.json');
  }

  /// Returns the library, from memory, a fresh disk copy, the network, or (if the network
  /// fails) a stale disk copy.
  Future<IconLibrary> load(String url, {bool refresh = false, String? title}) async {
    if (!isValidUrl(url)) throw const FormatException('图标库地址必须是 http/https 链接');
    if (!refresh && _memory[url] != null) return _memory[url]!;
    File? cache;
    try {
      cache = await _cacheFile(url);
    } catch (_) {}
    if (!refresh && cache != null && await cache.exists() && DateTime.now().difference(await cache.lastModified()) < _ttl) {
      try {
        return _memory[url] = IconLibrary.parse(url, jsonDecode(await cache.readAsString()), fallbackName: title ?? '图标库');
      } catch (_) {}
    }
    try {
      final text = await _fetch(url);
      final lib = IconLibrary.parse(url, jsonDecode(text), fallbackName: title ?? '图标库');
      if (cache != null) await cache.writeAsString(text).catchError((_) => cache!);
      return _memory[url] = lib;
    } catch (e) {
      if (cache != null && await cache.exists()) {
        try {
          return _memory[url] = IconLibrary.parse(url, jsonDecode(await cache.readAsString()), fallbackName: title ?? '图标库');
        } catch (_) {}
      }
      if (e is FormatException) rethrow;
      throw Exception('图标库加载失败：$e');
    }
  }

  Future<String> _fetch(String url) async {
    var uri = Uri.parse(url);
    for (var hop = 0; hop < 5; hop++) {
      final client = appHttpClient(trustAll: false, proxy: app.proxyForHost(uri.host, media: false), connect: const Duration(seconds: 12));
      try {
        final req = await client.getUrl(uri);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.acceptHeader, 'application/json,text/plain,*/*');
        final res = await req.close().timeout(const Duration(seconds: 20));
        final loc = res.headers.value(HttpHeaders.locationHeader);
        if (res.isRedirect && loc != null) {
          await res.drain<void>().catchError((_) {});
          uri = uri.resolve(loc);
          if (!(uri.isScheme('http') || uri.isScheme('https'))) throw const FormatException('图标库跳转到了不支持的地址');
          continue;
        }
        if (res.statusCode != 200) {
          await res.drain<void>().catchError((_) {});
          throw HttpException('服务器返回 ${res.statusCode}');
        }
        final b = BytesBuilder(copy: false);
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          b.add(chunk);
          if (b.length > _maxBytes) throw const FormatException('图标库文件过大');
        }
        return utf8.decode(b.takeBytes(), allowMalformed: true);
      } finally {
        client.close(force: true);
      }
    }
    throw const HttpException('跳转次数过多');
  }

  Future<void> clearCache() async {
    _memory.clear();
    try {
      final f = await _cacheFile('x');
      final dir = f.parent;
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
}
