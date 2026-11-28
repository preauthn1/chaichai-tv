import 'dart:convert';

import '../../app/app_state.dart';
import '../emby/emby_client.dart';

class AssrtSub {
  AssrtSub(this.id, this.title, this.lang);
  final int id;
  final String title, lang;
}

/// ASSRT (assrt.net) online subtitle search. Token is user-supplied.
class AssrtService {
  AssrtService(this.app);
  final AppState app;

  Future<Map<String, dynamic>> _get(String path, Map<String, String> q) async {
    final token = app.settings.s('sub.assrtToken');
    if (token.isEmpty) throw Exception('未配置 ASSRT Token');
    final d = buildDio(trustAll: false, proxy: app.proxyFor(media: false), baseUrl: 'https://api.assrt.net', receive: const Duration(seconds: 12));
    try {
      final r = await d.get(
        path,
        queryParameters: {'token': token, ...q},
        options: Options(responseType: ResponseType.plain),
      );
      final j = (jsonDecode('${r.data}') as Map).cast<String, dynamic>();
      if (j['status'] != 0) throw Exception('ASSRT 返回错误 ${j['status']}${j['errmsg'] != null ? '：${j['errmsg']}' : ''}');
      return j;
    } finally {
      d.close(force: true);
    }
  }

  Future<List<AssrtSub>> search(String q) async {
    final j = await _get('/v1/sub/search', {'q': q, 'cnt': '20', 'pos': '0'});
    final subs = ((j['sub'] as Map?)?['subs'] as List?) ?? const [];
    return [
      for (final s in subs.whereType<Map>())
        AssrtSub((s['id'] as num).toInt(), '${s['native_name'] ?? s['videoname'] ?? ''}', '${(s['lang'] as Map?)?['desc'] ?? ''}${s['subtype'] != null ? ' · ${s['subtype']}' : ''}'),
    ];
  }

  /// Returns the URL of the best text file inside the subtitle package.
  Future<String?> downloadUrl(int id) async {
    final j = await _get('/v1/sub/detail', {'id': '$id'});
    final subs = ((j['sub'] as Map?)?['subs'] as List?) ?? const [];
    if (subs.isEmpty) return null;
    final s = subs.first as Map;
    final files = (s['filelist'] as List?) ?? const [];
    String? pick(List<String> exts) {
      for (final f in files.whereType<Map>()) {
        final n = '${f['f'] ?? ''}'.toLowerCase();
        if (exts.any(n.endsWith)) {
          final n2 = n.contains('chs') || n.contains('简') || n.contains('sc');
          if (n2) return '${f['url']}';
        }
      }
      for (final f in files.whereType<Map>()) {
        final n = '${f['f'] ?? ''}'.toLowerCase();
        if (exts.any(n.endsWith)) return '${f['url']}';
      }
      return null;
    }

    return pick(['.ass', '.ssa']) ?? pick(['.srt', '.vtt']) ?? (s['url'] as String?);
  }
}
