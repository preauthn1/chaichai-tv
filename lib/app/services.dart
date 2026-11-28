import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/extra/assrt.dart';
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

  Future<void> _tick() async {
    try {
      final v = await systemChannel.invokeMethod<int>('rxBytes');
      if (v == null || v < 0) return;
      if (_last != null) bytesPerSecond.value = (v - _last!).clamp(0, 1 << 40).toDouble();
      _last = v;
    } catch (_) {}
  }
}

/// All long-lived services, created once at startup.
class Services {
  Services(this.app)
    : console = ConsoleServer(app),
      netSpeed = NetSpeedMonitor(),
      mihomo = MihomoService(app),
      trakt = TraktService(app),
      webdav = WebDavSync(app),
      dlna = DlnaService(app),
      update = UpdateService(app),
      fonts = FontService(app),
      assrt = AssrtService(app),
      introOutro = IntroOutroService(app) {
    app.mihomo = mihomo;
    console.svc = this;
    dlna.onPlay = (req) => navigate?.call('/player/dlna?url=${Uri.encodeComponent(req.url)}&title=${Uri.encodeComponent(req.title)}&t=${DateTime.now().millisecondsSinceEpoch}');
  }

  final AppState app;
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

  /// Set by the root widget: pushes a route (used by DLNA and the phone console).
  void Function(String location)? navigate;

  Future<void> start() async {
    final s = app.settings;
    if (s.s('ui.netSpeed') == 'always') netSpeed.acquire();
    unawaited(mihomo.restore());
    if (s.b('console.autostart')) unawaited(console.start().catchError((_) {}));
    if (s.b('dlna.enabled')) unawaited(dlna.start().catchError((_) {}));
    if (s.b('update.auto')) unawaited(update.check(silent: true).catchError((_) => null));
    unawaited(fonts.load());
    s.addListener(_onSettings);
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
