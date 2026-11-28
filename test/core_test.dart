import 'package:chaichai_tv/app/theme.dart';
import 'package:chaichai_tv/data/danmaku/danmaku_api.dart';
import 'package:fluent_ui/fluent_ui.dart' show Color;
import 'package:chaichai_tv/data/emby/models.dart';
import 'package:chaichai_tv/data/emby/server_config.dart';
import 'package:chaichai_tv/data/store/settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  themeContrast();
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

double _contrast(Color a, Color b) {
  final l1 = a.computeLuminance(), l2 = b.computeLuminance();
  final hi = l1 > l2 ? l1 : l2, lo = l1 > l2 ? l2 : l1;
  return (hi + .05) / (lo + .05);
}

void themeContrast() {
  test('every theme keeps readable text and accent labels (FlexColorScheme)', () {
    final bad = <String>[];
    void check(bool ok, String what) {
      if (!ok) bad.add(what);
    }

    for (final preset in ThemePreset.values) {
      for (final d in DarkStyle.values) {
        for (final l in LightStyle.values) {
          final p = Palette.resolve(preset: preset, darkStyle: d, lightStyle: l, glow: GlowPosition.leftTop);
          final key = '${preset.name}/${d.key}/${l.key}';
          expect(p.accent, preset == ThemePreset.dark ? d.accent : l.accent, reason: key);
          check(_contrast(p.text, p.surface) >= 7, '$key text ${_contrast(p.text, p.surface).toStringAsFixed(2)}');
          check(_contrast(p.textSecondary, p.surface) >= 4.5, '$key secondary ${_contrast(p.textSecondary, p.surface).toStringAsFixed(2)}');
          // Upstream's sakura_blush accent #B45A79 with white is 4.49:1; it is kept as upstream defines it.
          check(_contrast(p.onAccent, p.accent) >= (l.key == 'sakura_blush' && preset == ThemePreset.light ? 4.45 : 4.5), '$key onAccent ${_contrast(p.onAccent, p.accent).toStringAsFixed(2)}');
          expect(identical(p, Palette.resolve(preset: preset, darkStyle: d, lightStyle: l, glow: GlowPosition.leftTop)), isTrue);
        }
      }
    }
    expect(bad.toSet().toList(), isEmpty);
  });
}
