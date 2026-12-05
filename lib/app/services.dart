import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show RouteObserver, ModalRoute;

import '../data/extra/assrt.dart';
import '../data/extra/icon_library.dart';
import '../data/extra/intro_outro.dart';
import '../data/extra/trakt.dart';
import '../data/extra/update.dart';
import '../data/extra/webdav_sync.dart';
import '../features/dlna/dlna_service.dart';
import '../features/phone_config/console_server.dart';
import '../features/settings/fonts.dart';
import '../features/settings/mihomo_service.dart';
import 'app_state.dart';

const systemChannel = MethodChannel('io.chaichai.tv/system');

Future<String?>? _caBundle;

/// PEM file with the CAs Android trusts, for mpv's `tls-ca-file`. Exported once per run.
/// Null when unavailable (non-Android, export failed): mpv then keeps its own defaults.
Future<String?> caBundlePath() => _caBundle ??= systemChannel.invokeMethod<String>('caBundle').then<String?>((v) => v).catchError((Object _) {
  _caBundle = null;
  return null;
});

/// Samples the app's own received bytes (TrafficStats.getUidRxBytes) once a second.
class NetSpeedMonitor {
  final bytesPerSecond = ValueNotifier<double>(0);
  Timer? _t;
  int? _last;
  int _users = 0;

  void acquire() {
    if (_users++ == 0) _t = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void release() {
    if (--_users <= 0) {
      _users = 0;
      _t?.cancel();
      _t = null;
      _last = null;
    }
  }

  void dispose() {
    _t?.cancel();
    _users = 0;
    bytesPerSecond.dispose();
  }

  Future<void> _tick() async {
    try {
      final v = await systemChannel.invokeMethod<int>('rxBytes');
      if (_users == 0 || v == null || v < 0) return;
      if (_last != null) bytesPerSecond.value = (v - _last!).clamp(0, 1 << 40).toDouble();
      _last = v;
    } catch (_) {}
  }
}

/// All long-lived services, created once at startup.
class Services {
  Services(this.app, {IconLibraryService? icons})
    : console = ConsoleServer(app),
      netSpeed = NetSpeedMonitor(),
      mihomo = MihomoService(app),
      trakt = TraktService(app),
      webdav = WebDavSync(app),
      dlna = DlnaService(app),
      update = UpdateService(app),
      fonts = FontService(app),
      assrt = AssrtService(app),
      introOutro = IntroOutroService(app),
      icons = icons ?? IconLibraryService(app) {
    app.mihomo = mihomo;
    console.svc = this;
    dlna.onPlay = (req) => playUrl(req.url, req.title, cast: true);
  }

  final AppState app;
  final rootRoutes = RouteObserver<ModalRoute<dynamic>>();
  final ConsoleServer console;
  final NetSpeedMonitor netSpeed;
  final MihomoService mihomo;
  final TraktService trakt;
  final WebDavSync webdav;
  final DlnaService dlna;
  final UpdateService update;
  final FontService fonts;
  final AssrtService assrt;
  final IntroOutroService introOutro;
  final IconLibraryService icons;

  /// Set by the root widget: pushes a route (used by DLNA and the phone console).
  void Function(String location)? navigate;

  final _pushed = <String, DlnaPlayRequest>{};
  DlnaPlayRequest? pushed(String? key) => _pushed[key];

  void playUrl(String url, String title, {bool cast = false}) {
    final key = DateTime.now().microsecondsSinceEpoch.toString();
    _pushed[key] = DlnaPlayRequest(url, title);
    if (_pushed.length > 8) _pushed.remove(_pushed.keys.first);
    navigate?.call('/player/${cast ? 'dlna' : 'url'}?t=$key');
  }

  bool _started = false, _closed = false;
  Future<void> start() async {
    if (_started || _closed) return;
    _started = true;
    final s = app.settings;
    _onSettings();
    unawaited(mihomo.restore());
    if (s.b('console.autostart')) unawaited(console.start().catchError((_) {}));
    if (s.b('update.auto')) unawaited(update.check(silent: true).catchError((_) => null));
    unawaited(fonts.load().catchError((_) {}));
    s.addListener(_onSettings);
  }

  Future<void> shutdown() async {
    if (_closed) return;
    _closed = true;
    app.settings.removeListener(_onSettings);
    update.cancel();
    netSpeed.dispose();
    await Future.wait([console.shutdown(), dlna.stop(), mihomo.shutdown()]);
  }

  bool _dlnaOn = false, _speedOn = false;
  void _onSettings() {
    final s = app.settings;
    final dl = s.b('dlna.enabled');
    if (dl != _dlnaOn) {
      _dlnaOn = dl;
      dl ? unawaited(dlna.start().catchError((_) {})) : unawaited(dlna.stop());
    }
    final sp = s.s('ui.netSpeed') == 'always';
    if (sp != _speedOn) {
      _speedOn = sp;
      sp ? netSpeed.acquire() : netSpeed.release();
    }
  }
}
