import 'package:chaichai_tv/data/danmaku/danmaku_api.dart';
import 'package:chaichai_tv/data/emby/models.dart';
import 'package:chaichai_tv/data/emby/server_config.dart';
import 'package:chaichai_tv/data/store/settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('endpoint normalization strips scheme, port and trailing slash', () {
    final e = Endpoint.normalize('http', 'https://emby.example.com:8920/emby/', 8096, '');
    expect(e.protocol, 'https');
    expect(e.host, 'emby.example.com');
    expect(e.port, 8920);
    expect(e.path, 'emby');
    expect(e.baseUrl, 'https://emby.example.com:8920/emby/');
  });

  test('settings descriptors coerce and reject invalid values', () {
    final size = settingIndex['theme.cardSize']!;
    expect(size.coerce('99'), size.max);
    expect(settingIndex['dm.enabled']!.coerce('1'), true);
    expect(settingIndex['net.mode']!.coerce('bogus'), isNull);
    for (final d in settingDefs) {
      expect(d.coerce(d.defaultValue), isNotNull, reason: d.key);
      expect(settingSections.any((s) => s.id == d.section), isTrue, reason: d.key);
    }
  });

  test('ticks conversion', () {
    expect(ticksToDuration(10000000 * 90), const Duration(seconds: 90));
    expect(durationToTicks(const Duration(seconds: 2)), 20000000);
  });

  test('danmaku p field parsing', () {
    final c = DanmakuComment.parse('12.5,5,16777215,u1', '你好')!;
    expect(c.time, closeTo(12.5, 1e-9));
    expect(c.mode, DanmakuMode.top);
    expect(DanmakuComment.parse('1,1,0', '  '), isNull);
    final w = DanmakuComment.parse('1,1,0', '&lt;b&gt;A&amp;B')!;
    expect(w.text, '<b>A&B');
    expect(w.color.toARGB32(), 0xFFFFFFFF);
    expect(c.text, '你好');
  });
}
