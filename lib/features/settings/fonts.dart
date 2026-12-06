import 'dart:io';

import 'package:uuid/uuid.dart';

import 'package:path_provider/path_provider.dart';

import '../../app/app_state.dart';

/// Subtitle fonts uploaded from the phone (ttf/otf/ttc), stored in app-private
/// storage and handed to libass via mpv's sub-fonts-dir.
class FontService {
  FontService(this.app);
  final AppState app;
  String dir = '';
  List<File> fonts = [];
  final _available = <String>{};

  static const maxBytes = 40 * 1024 * 1024;
  static final _ok = RegExp(r'\.(ttf|otf|ttc)$', caseSensitive: false);

  Future<void> load() async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}/fonts');
    await d.create(recursive: true);
    dir = d.path;
    final found = <File>[];
    await for (final entity in d.list(followLinks: false)) {
      if (entity is File && _ok.hasMatch(entity.path)) found.add(entity);
    }
    found.sort((a, b) => a.path.compareTo(b.path));
    fonts = found;
    _available
      ..clear()
      ..addAll(found.map((f) => f.path.split('/').last));
  }

  String _safe(String name) {
    final base = name.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'[^\w.\-\u4e00-\u9fff ]'), '_');
    return base.isEmpty ? 'font.ttf' : base;
  }

  Future<String> save(String name, Stream<List<int>> stream) async {
    if (!_ok.hasMatch(name)) throw const FormatException('只支持 ttf / otf / ttc 字体');
    if (dir.isEmpty) await load();
    final out = File('$dir/${const Uuid().v4()}.part');
    final sink = out.openWrite();
    var size = 0;
    try {
      await sink.addStream(
        stream.map((chunk) {
          size += chunk.length;
          if (size > maxBytes) throw const FormatException('字体文件超过 40 MB');
          return chunk;
        }),
      );
      await sink.flush();
      await sink.close();
      if (size < 12) throw const FormatException('字体文件无效');
      final filename = _safe(name);
      await out.rename('$dir/$filename');
      await load();
      return filename;
    } finally {
      await sink.close();
      if (await out.exists()) await out.delete();
    }
  }

  Future<void> delete(String name) async {
    if (dir.isEmpty) await load();
    final f = File('$dir/${_safe(name)}');
    if (await f.exists()) await f.delete();
    if (app.settings.s('sub.font') == _safe(name)) await app.settings.set('sub.font', '');
    await load();
  }

  String? get selectedName {
    final n = app.settings.s('sub.font');
    if (n.isEmpty) return null;
    return n.replaceAll(RegExp(r'\.(ttf|otf|ttc)$', caseSensitive: false), '');
  }

  String? get selectedPath {
    final n = app.settings.s('sub.font');
    if (n.isEmpty) return null;
    if (dir.isEmpty || !_ok.hasMatch(n) || _safe(n) != n) return null;
    final f = File('$dir/$n');
    return _available.contains(n) ? f.path : null;
  }

  List<String> get names => [for (final f in fonts) f.path.split('/').last];
}
