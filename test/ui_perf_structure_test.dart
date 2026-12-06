import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String relative) => File(relative).readAsStringSync();
String _withoutComments(String s) => s.replaceAll(RegExp(r'//[^\n]*|/\*[\s\S]*?\*/'), '');

void main() {
  test('root and shell do not rebuild every routed screen on unrelated settings writes', () {
    final s = _source('lib/app/router.dart');
    final app = s.substring(s.indexOf('class _ChaiChaiAppState'));
    final shell = s.substring(s.indexOf('class _AppShellState'), s.indexOf('class _Clock'));
    expect(app, isNot(contains('widget.app.addListener(_rebuild)')));
    expect(app, contains('widget.app.settings.addListener(_onAppearanceSettings)'));
    expect(app, contains("s.s('theme.preset')"));
    expect(app, contains("s.s('ui.resolutionLabel')"));
    expect(shell, contains('String get _currentOverlayKey'));
    expect(shell, isNot(contains('void _onSettings() => setState(() {})')));
  });

  test('home focus does not rebuild every media row and backdrop work is isolated', () {
    final s = _source('lib/features/home/home_page.dart');
    expect(s, contains('final _focused = ValueNotifier<MediaItem?>(null)'));
    expect(s, contains('Timer(const Duration(milliseconds: 280)'));
    expect(s, contains('ValueListenableBuilder<MediaItem?>'));
    expect(s, contains('RepaintBoundary'));
    expect(s, isNot(contains('onFocusItem: (i) => setState')));
  });

  test('network images decode at bounded layout dimensions and caches are bounded', () {
    final image = _source('lib/app/ui/tv_widgets.dart');
    final main = _source('lib/main.dart');
    expect(image, contains('memCacheWidth: width'));
    expect(image, contains('memCacheHeight: height'));
    expect(main, contains('maximumSize = 160'));
    expect(main, contains('maximumSizeBytes = 64 << 20'));
    expect(main, contains('maxNrOfCacheObjects: 220'));
  });

  test('font scans are asynchronous and the icon grid is clipped', () {
    final fonts = _withoutComments(_source('lib/features/settings/fonts.dart'));
    final icons = _source('lib/features/servers/server_icon_page.dart');
    expect(fonts, isNot(contains('.listSync(')));
    expect(fonts, contains('await for (final entity in d.list('));
    expect(icons, contains('clipBehavior: Clip.hardEdge'));
    expect(icons, isNot(contains('clipBehavior: Clip.none')));
  });

  test('timer, settings and pagination paths rebuild only what changed', () {
    final player = _source('lib/features/player/player_page.dart');
    final settings = _source('lib/features/settings/settings_page.dart');
    final fonts = _source('lib/features/settings/tools_pages.dart');
    final library = _source('lib/features/library/library_page.dart');
    expect(player, contains('Widget _videoLayer('));
    expect(player, contains('_videoCacheKey == key'));
    expect(settings, contains('String _signature()'));
    expect(settings, contains('if (next == _sig || !mounted) return;'));
    expect(fonts, contains("final next = widget.app.settings.s('sub.font');"));
    expect(library, contains('!_prefetchQueued'));
  });
}
