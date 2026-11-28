import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../app/app_state.dart';

/// Subtitle fonts uploaded from the phone (ttf/otf/ttc), stored in app-private
/// storage and handed to libass via mpv's sub-fonts-dir.
class FontService {
  FontService(this.app);
  final AppState app;
  late String dir;
  List<File> fonts = [];

  static const maxBytes = 40 * 1024 * 1024;
  static final _ok = RegExp(r'\.(ttf|otf|ttc)$', caseSensitive: false);

  Future<void> load() async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}/fonts');
    await d.create(recursive: true);
    dir = d.path;
    fonts = d.listSync().whereType<File>().where((f) => _ok.hasMatch(f.path)).toList()..sort((a, b) => a.path.compareTo(b.path));
  }

  String _safe(String name) {
    final base = name.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'[^\w.\-\u4e00-\u9fff ]'), '_');
    return base.isEmpty ? 'font.ttf' : base;
  }

  Future<String> save(String name, List<int> bytes) async {
    if (!_ok.hasMatch(name)) throw const FormatException('只支持 ttf / otf / ttc 字体');
    if (bytes.length > maxBytes) throw const FormatException('字体文件超过 40 MB');
    if (bytes.length < 12) throw const FormatException('字体文件无效');
    final f = File('$dir/${_safe(name)}');
    await f.writeAsBytes(bytes, flush: true);
    await load();
    return f.path.split('/').last;
  }

  Future<void> delete(String name) async {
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
    final f = File('$dir/$n');
    return f.existsSync() ? f.path : null;
  }

  List<String> get names => [for (final f in fonts) f.path.split('/').last];
}
