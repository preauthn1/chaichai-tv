import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:pad/pad.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../app/app_state.dart';
import '../../app/services.dart';
import '../../app/theme.dart';
import '../../app/ui/tv_widgets.dart';
import '../../data/danmaku/danmaku_api.dart';
import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import '../../data/emby/server_config.dart';
import '../../data/extra/intro_outro.dart';
import '../../data/store/settings.dart' as st;
import 'danmaku_layer.dart';
import 'danmaku_loader.dart';
import 'media3_engine.dart';
import 'media_relay.dart';
import 'playback.dart';

/// Full-screen player (mpv via media_kit) with danmaku overlay, track/version menus,
/// speed, subtitle delay/style, intro/outro skip, next-episode, progress reporting,
/// error recovery (retry, switch route, transcode). Media3 engine is delegated.
class PlayerPage extends StatefulWidget {
  const PlayerPage({required this.app, required this.svc, required this.itemId, this.serverId, this.mediaSourceId, this.startTicks, this.directUrl, this.title, super.key});
  final AppState app;
  final Services svc;
  final String itemId;
  final String? serverId, mediaSourceId, directUrl, title;
  final int? startTicks;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

enum _Overlay { none, controls, menu }

class _PlayerPageState extends State<PlayerPage> {
  late final mk.Player _player;
  late final mkv.VideoController _video;
  final _dm = DanmakuDriver();
  final _subs = <StreamSubscription>[];
  late ServerConfig? _server;
  EmbyClient? _client;
  bool _ownClient = false;

  MediaItem? _item;
  PlaybackPlan? _plan;
  MediaStream? _audio, _subtitle;
  String? _error, _errorDetail;
  MediaProxyRelay? _relay;
  final _mpvLog = <String>[];
  bool _loading = true, _buffering = true, _firstFrame = false;
  _Overlay _overlay = _Overlay.none;
  Timer? _hideTimer, _tick, _report;
  Duration _pos = Duration.zero, _dur = Duration.zero, _buffer = Duration.zero;
  bool _playing = false;
  double _speed = 1;
  int _subDelayMs = 0;
  DanmakuMatch? _dmMatch;
  bool _dmOn = true;
  SkipSegments? _skip;
  bool _introPrompted = false, _outroPrompted = false;
  String? _skipPrompt;
  MediaItem? _next;
  bool _nextPrompted = false;
  DateTime? _lastBack;
  String _resize = 'fit';
  int _attempt = 0;
  bool _forceTranscode = false;
  bool _stoppedReported = false;
  Duration? _seekPreview;
  Timer? _seekCommit;

  AppState get app => widget.app;
  bool get _isDlna => widget.directUrl != null;

  @override
  void initState() {
    super.initState();
    unawaited(WakelockPlus.enable());
    final s = app.settings;
    _speed = s.d('player.defaultSpeed');
    _resize = s.s('player.resize');
    _dmOn = s.b('dm.enabled');
    _subDelayMs = s.i('sub.delayMs');
    _dm.offset = s.d('dm.offsetSec');
    final dec = s.s('decoder.mode');
    _player = mk.Player(
      configuration: mk.PlayerConfiguration(bufferSize: s.i('decoder.bufferMb') * 1024 * 1024, libass: true, title: widget.title ?? '柴柴TV', logLevel: mk.MPVLogLevel.warn),
    );
    _video = mkv.VideoController(
      _player,
      configuration: mkv.VideoControllerConfiguration(
        enableHardwareAcceleration: dec != 'sw',
        hwdec: switch (dec) {
          'hw' => 'mediacodec',
          'hw_copy' => 'mediacodec-copy',
          'sw' => 'no',
          _ => 'auto-safe',
        },
        androidAttachSurfaceAfterVideoParameters: false,
      ),
    );
    _subs.addAll([
      _player.stream.position.listen((p) => _pos = p),
      _player.stream.duration.listen((d) => setState(() => _dur = d)),
      _player.stream.buffer.listen((b) => _buffer = b),
      _player.stream.playing.listen((p) => setState(() => _playing = p)),
      _player.stream.buffering.listen((b) => setState(() => _buffering = b)),
      _player.stream.width.listen((w) {
        if ((w ?? 0) > 0 && !_firstFrame) setState(() => _firstFrame = true);
      }),
      _player.stream.completed.listen((c) {
        if (c) unawaited(_onCompleted());
      }),
      _player.stream.error.listen(_onError),
      _player.stream.log.listen((l) {
        if (l.level == 'error' || l.level == 'warn') {
          _mpvLog.add('[${l.prefix}] ${l.text}');
          if (_mpvLog.length > 40) _mpvLog.removeAt(0);
        }
      }),
    ]);
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) => _onTick());
    if (s.s('ui.netSpeed') != 'off') widget.svc.netSpeed.acquire();
    unawaited(_init());
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    unawaited(_reportStopped());
    for (final s in _subs) {
      s.cancel();
    }
    _hideTimer?.cancel();
    _tick?.cancel();
    _report?.cancel();
    _seekCommit?.cancel();
    unawaited(_player.dispose());
    unawaited(_relay?.close());
    if (_ownClient) _client?.close();
    if (app.settings.s('ui.netSpeed') != 'off') widget.svc.netSpeed.release();
    unawaited(WakelockPlus.disable());
    super.dispose();
  }

  Future<void> _init() async {
    if (_isDlna) {
      await _openUrl(widget.directUrl!, const {}, Duration.zero);
      setState(() => _loading = false);
      return;
    }
    _server = widget.serverId == null ? app.servers.active : app.servers.byId(widget.serverId!);
    if (_server == null) return setState(() => _error = '找不到服务器');
    if (_server!.id == app.servers.activeId && app.client != null) {
      _client = app.client;
    } else {
      _client = app.clientFor(_server!);
      _ownClient = true;
    }
    try {
      final item = await _client!.item(widget.itemId);
      _item = item;
      if (app.settings.s('player.engine') == 'media3' && Media3Engine.supported) {
        // Hand over to the native Media3 Activity and close this page.
        await Media3Engine(app).play(_client!, item, startTicks: widget.startTicks ?? 0, sourceId: widget.mediaSourceId);
        if (mounted) context.pop();
        return;
      }
      await _start(startTicks: widget.startTicks ?? (item.userData?.playbackPositionTicks ?? 0));
      unawaited(_loadExtras());
    } catch (e) {
      _fail('$e', detail: e is EmbyException ? '请求URL: ${e.url ?? ''}\n状态码: ${e.status ?? '-'}' : null);
    }
  }

  String get _group => _item?.seriesId ?? _item?.id ?? widget.itemId;

  Future<void> _start({required int startTicks, MediaSource? source, MediaStream? audio, MediaStream? subtitle, bool keepTracks = false}) async {
    final item = _item!;
    final s = app.settings;
    final sid = _server!.id;
    setState(() {
      _loading = true;
      _error = null;
      _firstFrame = false;
    });
    final src = source ?? pickVersion(item.mediaSources, s, app.memory, sid, _group, preferId: widget.mediaSourceId);
    final a = keepTracks ? audio : (audio ?? pickAudio(src, s, app.memory, sid, _group));
    final sub = keepTracks ? subtitle : (subtitle ?? pickSubtitle(src, s, app.memory, sid, _group, a));
    final plan = await resolvePlayback(_client!, item, s, source: src, audio: a, subtitle: sub, startTicks: startTicks, forceTranscode: _forceTranscode);
    _plan = plan;
    _audio = a;
    _subtitle = sub;
    final rememberedSub = app.memory.subtitle(sid, _group);
    if (rememberedSub != null && rememberedSub['delayMs'] is num) _subDelayMs = (rememberedSub['delayMs'] as num).toInt();
    await _openUrl(plan.url, plan.headers, plan.method == 'Transcode' ? Duration.zero : ticksToDuration(startTicks));
    await _applyTracks();
    setState(() => _loading = false);
    _stoppedReported = false;
    await _reportStart();
  }

  Future<void> _openUrl(String url, Map<String, String> headers, Duration start) async {
    _mpvLog.clear();
    final np = _player.platform;
    if (np is mk.NativePlayer) {
      final s = app.settings;
      await np.setProperty('sub-scale', '${s.i('sub.size') / 100}');
      await np.setProperty('sub-color', '#${s.s('sub.color').substring(2)}');
      await np.setProperty('sub-border-size', '${s.i('sub.border')}');
      await np.setProperty('sub-margin-y', '${s.i('sub.bottomMargin')}');
      await np.setProperty('sub-ass-override', s.s('sub.assOverride'));
      await np.setProperty('sub-delay', '${_subDelayMs / 1000}');
      await np.setProperty('cache-secs', '${s.i('decoder.bufferSec')}');
      await np.setProperty('demuxer-max-bytes', '${s.i('decoder.bufferMb')}MiB');
      if (s.b('decoder.audioPassthrough')) await np.setProperty('audio-spdif', 'ac3,eac3,dts,dts-hd,truehd');
      final font = widget.svc.fonts.selectedPath;
      if (font != null) {
        await np.setProperty('sub-fonts-dir', widget.svc.fonts.dir);
        await np.setProperty('sub-font', widget.svc.fonts.selectedName ?? '');
      }
      // Local proxy so mpv's own HTTP requests follow the app's network setting.
      // mpv cannot answer mihomo's 407 challenge (no realm), so credentials are added by a
      // loopback relay that forwards only to this server's hosts.
      final proxy = _server == null ? null : app.proxyForServer(_server!);
      if (proxy != null) {
        _relay ??= await MediaProxyRelay.start(proxy);
        await np.setProperty('http-proxy', _relay!.url);
      } else {
        await np.setProperty('http-proxy', '');
      }
      if (_server?.trustAllCerts == true) await np.setProperty('tls-verify', 'no');
      await np.setProperty('network-timeout', '30');
      // HTTPS servers behind CDNs: let mpv reconnect instead of failing on a dropped range.
      await np.setProperty('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5');
    }
    // Properties above (proxy, TLS) must be in place before the stream is opened.
    await _player.open(mk.Media(url, httpHeaders: headers, start: start > Duration.zero ? start : null), play: true);
    await _player.setRate(_speed);
  }

  /// Map Emby stream indexes onto mpv track ids (mpv ids are 1-based per type).
  Future<void> _applyTracks() async {
    final plan = _plan!;
    final src = plan.source;
    // External subtitles: add those the server delivers externally.
    for (final (url, title, lang) in plan.externalSubs) {
      if (_subtitle != null && (_subtitle!.isExternal || _subtitle!.deliveryMethod == 'External') && _subtitle!.label == title) {
        await _player.setSubtitleTrack(mk.SubtitleTrack.uri(url, title: title, language: lang));
        break;
      }
    }
    if (plan.method == 'Transcode') return; // server already burned/selected tracks
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final tracks = _player.state.tracks;
    if (_audio != null) {
      final ai = src.audios.indexOf(_audio!);
      final real = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
      if (ai >= 0 && ai < real.length) await _player.setAudioTrack(real[ai]);
    }
    if (_subtitle == null) {
      await _player.setSubtitleTrack(mk.SubtitleTrack.no());
    } else if (!_subtitle!.isExternal) {
      final internal = src.subtitles.where((s) => !s.isExternal).toList();
      final si = internal.indexOf(_subtitle!);
      final real = tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no' && !t.uri).toList();
      if (si >= 0 && si < real.length) await _player.setSubtitleTrack(real[si]);
    }
  }

  Future<void> _loadExtras() async {
    final item = _item!;
    final sid = _server!.id;
    // Danmaku
    if (app.danmakuSources.any((s) => s.enabled)) {
      final r = await DanmakuLoader(app).load(sid, item, source: _plan?.source);
      if (r != null && mounted) {
        _applyDanmaku(r.$1, r.$2);
      }
    }
    // Skip segments
    final seg = await widget.svc.introOutro.resolve(sid, item);
    if (mounted) setState(() => _skip = seg);
    // Next episode
    if (item.isEpisode && item.seriesId != null) {
      try {
        final eps = await _client!.episodes(item.seriesId!);
        final i = eps.indexWhere((e) => e.id == item.id);
        if (i >= 0 && i + 1 < eps.length) _next = eps[i + 1];
      } catch (_) {}
    }
    // Trakt cloud progress prompt
    unawaited(
      widget.svc.trakt
          .compareProgress(item, _pos)
          .then((cloud) async {
            if (cloud == null || !mounted) return;
            if (await confirmTv(context, 'Trakt 云端进度', '云端记录播放到 ${formatDuration(cloud)}，是否跳转？', ok: '跳转播放')) await _player.seek(cloud);
          })
          .catchError((_) {}),
    );
  }

  void _applyDanmaku(DanmakuMatch m, List<DanmakuComment> all) {
    final s = app.settings;
    final filtered = filterDanmaku(
      all,
      blockWords: s.s('dm.blockWords').split('\n'),
      scroll: s.b('dm.scroll'),
      top: s.b('dm.top'),
      bottom: s.b('dm.bottom'),
      colorful: s.b('dm.colorful'),
      densityPer10s: s.i('dm.density'),
    );
    _dm.setComments(filtered);
    setState(() => _dmMatch = m);
    app.toast('已加载 ${filtered.length} 条弹幕：${m.animeTitle} ${m.episodeTitle}');
  }

  void _onTick() {
    if (!mounted) return;
    final secs = _pos.inMilliseconds / 1000;
    if (_dmOn) _dm.tick(secs, playing: _playing && !_buffering);
    final s = app.settings;
    final sk = _skip;
    if (sk != null && _playing) {
      if (s.b('skip.intro') && sk.hasIntro && !_introPrompted && secs >= (sk.introStart ?? 0) && secs < sk.introEnd! - 1) {
        _introPrompted = true;
        if (s.b('skip.introConfirm')) {
          setState(() => _skipPrompt = 'intro');
          Timer(Duration(seconds: s.i('skip.promptSec').clamp(3, 30)), () {
            if (mounted && _skipPrompt == 'intro') setState(() => _skipPrompt = null);
          });
        } else {
          unawaited(_player.seek(Duration(milliseconds: (sk.introEnd! * 1000).round())));
          app.toast('已跳过片头');
        }
      }
      if (s.b('skip.outro') && sk.hasOutro && !_outroPrompted && secs >= sk.outroStart! && _dur.inSeconds > 0) {
        _outroPrompted = true;
        if (s.b('skip.outroConfirm')) {
          setState(() => _skipPrompt = 'outro');
        } else {
          unawaited(_onCompleted());
        }
      }
    }
    // Next-episode prompt in the last 30 s when no outro marker exists.
    if (_next != null && !_nextPrompted && _dur.inSeconds > 120 && (_dur - _pos).inSeconds <= 30 && (sk?.hasOutro != true)) {
      _nextPrompted = true;
      setState(() => _skipPrompt = 'next');
    }
    if (_overlay != _Overlay.none || _seekPreview != null) setState(() {});
  }

  Future<void> _onCompleted() async {
    await _reportStopped();
    if (_next != null && app.settings.b('player.autoNext') && mounted) {
      final n = _next!;
      context.pushReplacement('/player/${n.id}?server=${_server!.id}&start=0&t=${DateTime.now().millisecondsSinceEpoch}');
    } else if (mounted) {
      context.pop();
    }
  }

  void _onError(String e) {
    if (!mounted || _error != null) return;
    if (_firstFrame && _attempt == 0) {
      // Transient mid-playback error: one silent retry from the current position.
      _attempt++;
      unawaited(_retry());
      return;
    }
    final via = _relay != null ? '经由代理（${app.settings.s('net.mode') == 'mihomo' ? 'mihomo 节点' : '自定义代理'}）' : '直连';
    _fail(
      '播放失败：$e',
      detail: [if (_plan != null) '方法: ${_plan!.method} · $via', if (_plan != null) '地址: ${_redact(_plan!.url)}', if (_mpvLog.isNotEmpty) '播放器日志:\n${_mpvLog.map(_redact).join('\n')}'].join('\n'),
    );
  }

  static String _redact(String t) => t.replaceAll(RegExp(r'((?:api_key|ApiKey|X-Emby-Token|Token)[=:]\s*"?)[^&"\s,]+', caseSensitive: false), r'$1***');

  void _fail(String msg, {String? detail}) {
    if (!mounted) return;
    setState(() {
      _error = msg;
      _errorDetail = detail;
      _loading = false;
    });
  }

  Future<void> _retry({bool transcode = false}) async {
    _forceTranscode = transcode || _forceTranscode;
    final at = durationToTicks(_pos);
    setState(() => _error = null);
    try {
      await _start(startTicks: at > 0 ? at : (widget.startTicks ?? 0), source: _plan?.source, audio: _audio, subtitle: _subtitle, keepTracks: true);
    } catch (e) {
      _fail('$e');
    }
  }

  // ---------------- reporting ----------------
  Map<String, dynamic> _progressBody({String? event}) => {
    'ItemId': _item?.id,
    'MediaSourceId': _plan?.source.id,
    'PlaySessionId': _plan?.playSessionId,
    'PositionTicks': durationToTicks(_pos),
    'IsPaused': !_playing,
    'IsMuted': false,
    'PlayMethod': switch (_plan?.method) {
      'Transcode' => 'Transcode',
      'DirectStream' => 'DirectStream',
      _ => 'DirectPlay',
    },
    'AudioStreamIndex': _audio?.index,
    'SubtitleStreamIndex': _subtitle?.index ?? -1,
    'PlaybackRate': _speed,
    'CanSeek': true,
    'EventName': ?event,
  };

  Future<void> _reportStart() async {
    if (_client == null || _item == null) return;
    try {
      await _client!.reportStart(_progressBody());
    } catch (_) {}
    _report?.cancel();
    _report = Timer.periodic(Duration(seconds: app.settings.i('player.reportInterval')), (_) async {
      try {
        await _client!.reportProgress(_progressBody(event: 'TimeUpdate'));
      } catch (_) {}
    });
    unawaited(widget.svc.trakt.scrobble(_item!, 'start', _progress).catchError((_) {}));
  }

  double get _progress => _dur.inMilliseconds == 0 ? 0 : (_pos.inMilliseconds / _dur.inMilliseconds * 100).clamp(0, 100);

  Future<void> _reportStopped() async {
    if (_stoppedReported || _client == null || _item == null || _plan == null) return;
    _stoppedReported = true;
    _report?.cancel();
    final body = _progressBody();
    try {
      await _client!.reportStopped(body);
      if (_plan!.source.liveStreamId != null) await _client!.closeLiveStream(_plan!.source.liveStreamId!);
    } catch (_) {}
    unawaited(widget.svc.trakt.scrobble(_item!, 'stop', _progress).catchError((_) {}));
    app.homeCache.clear();
  }

  // ---------------- input ----------------
  void _showControls() {
    setState(() => _overlay = _Overlay.controls);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _overlay == _Overlay.controls) setState(() => _overlay = _Overlay.none);
    });
  }

  void _seekBy(int seconds) {
    final base = _seekPreview ?? _pos;
    var t = base + Duration(seconds: seconds);
    if (t < Duration.zero) t = Duration.zero;
    if (_dur > Duration.zero && t > _dur) t = _dur - const Duration(seconds: 1);
    setState(() => _seekPreview = t);
    _showControls();
    _seekCommit?.cancel();
    _seekCommit = Timer(const Duration(milliseconds: 650), () async {
      final target = _seekPreview;
      if (target == null) return;
      await _player.seek(target);
      _dm.reset();
      if (mounted) setState(() => _seekPreview = null);
    });
  }

  bool _holdSpeed = false;
  Timer? _holdTimer;

  bool _isOk(LogicalKeyboardKey k) => k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter;

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    final key = e.logicalKey;
    // Hold OK: temporary fast-forward rate; release restores. Short press still toggles pause.
    if (_isOk(key) && _skipPrompt == null && _error == null && _overlay != _Overlay.menu) {
      final hold = app.settings.d('player.holdSpeed');
      if (e is KeyDownEvent) {
        _holdTimer?.cancel();
        if (hold > 1) {
          _holdTimer = Timer(const Duration(milliseconds: 450), () {
            _holdSpeed = true;
            unawaited(_player.setRate(hold));
            app.toast('${hold}x 快进中，松开恢复');
          });
          return KeyEventResult.handled;
        }
      } else if (e is KeyRepeatEvent) {
        return KeyEventResult.handled;
      } else if (e is KeyUpEvent) {
        final wasPending = _holdTimer?.isActive ?? false;
        _holdTimer?.cancel();
        if (_holdSpeed) {
          _holdSpeed = false;
          unawaited(_player.setRate(_speed));
          return KeyEventResult.handled;
        }
        if (wasPending) {
          _player.playOrPause();
          _showControls();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
    }
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    if (_error != null || _overlay == _Overlay.menu) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final step = app.settings.i('player.seekStep');
    final repeat = e is KeyRepeatEvent;
    if (_skipPrompt != null && (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter)) {
      _acceptSkip();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-(repeat ? step * 3 : step));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(repeat ? step * 3 : step);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.mediaPlayPause || k == LogicalKeyboardKey.space) {
      if (repeat) return KeyEventResult.handled;
      _player.playOrPause();
      _showControls();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlay) {
      _player.play();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPause) {
      _player.pause();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.contextMenu || k == LogicalKeyboardKey.keyM) {
      if (repeat) return KeyEventResult.handled;
      unawaited(_openMenu());
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _showControls();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaTrackNext && _next != null) {
      unawaited(_onCompleted());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<bool> _onBack() async {
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    if (_skipPrompt != null) {
      setState(() => _skipPrompt = null);
      return true;
    }
    if (_overlay == _Overlay.controls) {
      setState(() => _overlay = _Overlay.none);
      return true;
    }
    if (app.settings.b('player.backTwiceExit') && _error == null) {
      final now = DateTime.now();
      if (_lastBack == null || now.difference(_lastBack!) > const Duration(seconds: 2)) {
        _lastBack = now;
        app.toast('再按一次返回退出播放');
        return true;
      }
    }
    await _reportStopped();
    if (mounted) context.pop();
    return true;
  }

  void _acceptSkip() {
    final p = _skipPrompt;
    setState(() => _skipPrompt = null);
    if (p == 'intro' && _skip?.introEnd != null) {
      _player.seek(Duration(milliseconds: (_skip!.introEnd! * 1000).round()));
      _dm.reset();
    } else if (p == 'outro' || p == 'next') {
      unawaited(_onCompleted());
    }
  }

  // ---------------- menus ----------------
  Future<void> _openMenu() async {
    setState(() => _overlay = _Overlay.menu);
    try {
      final r = await pickTv<String>(
        context,
        title: '播放菜单',
        options: [
          ('speed', '倍速', '${_speed}x'),
          if (_item != null && _item!.mediaSources.length > 1) ('version', '版本选择', _plan == null ? null : versionLabel(_plan!.source)),
          if ((_plan?.source.audios.length ?? 0) > 0) ('audio', '音轨选择', _audio?.label),
          ('subtitle', '字幕选择', _subtitle?.label ?? '关闭'),
          ('subdelay', '字幕延迟', '${(_subDelayMs / 1000).toStringAsFixed(1)} 秒'),
          ('onlinesub', '在线字幕', 'ASSRT 搜索'),
          ('danmaku', '弹幕', _dmMatch == null ? (_dmOn ? '未匹配' : '已关闭') : '${_dmOn ? '开' : '关'} · ${_dm.count} 条'),
          ('resize', '画面比例', _resizeLabel(_resize)),
          ('quality', '转码质量', _plan?.method == 'Transcode' ? '转码中' : '直接播放'),
          if (_item?.isEpisode == true) ('episodes', '选集', null),
          ('skipmark', '片头片尾', _skip == null ? '未标记' : _skip!.source),
          if (_item != null && _item!.chapters.isNotEmpty) ('chapters', '章节', '${_item!.chapters.length} 个'),
          if (_server != null && _server!.backupRoutes.isNotEmpty) ('route', '切换线路', _server!.activeRoute?.alias ?? '主线路'),
          ('info', '媒体信息', null),
          ('restart', '重播', null),
        ],
      );
      if (!mounted || r == null) return;
      switch (r) {
        case 'speed':
          final v = await pickTv<double>(
            context,
            title: '倍速',
            selected: _speed,
            options: [
              for (final x in [0.5, 1.0, 1.2, 1.5, 1.7, 2.0, 2.5, 3.0]) (x, '${x}x', null),
            ],
          );
          if (v != null) {
            _speed = v;
            await _player.setRate(v);
          }
        case 'version':
          await _menuVersion();
        case 'audio':
          await _menuAudio();
        case 'subtitle':
          await _menuSubtitle();
        case 'subdelay':
          await _menuSubDelay();
        case 'onlinesub':
          await _menuOnlineSub();
        case 'danmaku':
          await _menuDanmaku();
        case 'resize':
          final v = await pickTv<String>(
            context,
            title: '画面比例',
            selected: _resize,
            options: [
              for (final x in ['fit', 'fill', 'zoom', '16:9', '4:3']) (x, _resizeLabel(x), null),
            ],
          );
          if (v != null) setState(() => _resize = v);
        case 'quality':
          await _menuQuality();
        case 'episodes':
          await _menuEpisodes();
        case 'skipmark':
          await _menuSkipMark();
        case 'chapters':
          final c = await pickTv<int>(context, title: '章节', options: [for (final ch in _item!.chapters) (ch.startTicks, ch.name ?? '', formatDuration(ticksToDuration(ch.startTicks)))]);
          if (c != null) await _player.seek(ticksToDuration(c));
        case 'route':
          final routes = _server!.backupRoutes;
          final v = await pickTv<String>(
            context,
            title: '切换线路',
            selected: _server!.activeBackupRouteId ?? '',
            options: [('', '主线路', _server!.primaryEndpoint.display), for (final b in routes) (b.id, b.alias, b.endpoint.display)],
          );
          if (v != null) {
            await app.switchRoute(_server!, v.isEmpty ? null : v);
            _server = app.servers.byId(_server!.id);
            if (_ownClient) _client?.close();
            _client = app.clientFor(_server!);
            _ownClient = true;
            await _retry();
          }
        case 'info':
          await _showInfo();
        case 'restart':
          await _player.seek(Duration.zero);
          _dm.reset();
          _introPrompted = _outroPrompted = _nextPrompted = false;
      }
    } finally {
      if (mounted) setState(() => _overlay = _Overlay.none);
    }
  }

  String _resizeLabel(String r) => switch (r) {
    'fill' => '拉伸',
    'zoom' => '裁切',
    '16:9' => '16:9',
    '4:3' => '4:3',
    _ => '自动',
  };

  Future<void> _menuVersion() async {
    final list = sortVersions(_item!.mediaSources, app.settings);
    final v = await pickTv<String>(context, title: '版本选择', selected: _plan?.source.id, options: [for (final m in list) (m.id, m.name ?? versionLabel(m), mediaInfoTags(m).join(' · '))]);
    if (v == null || v == _plan?.source.id) return;
    final m = _item!.mediaSources.firstWhere((x) => x.id == v);
    await app.memory.setVersion(_server!.id, _group, versionDescriptor(m));
    await _start(startTicks: durationToTicks(_pos), source: m);
  }

  Future<void> _menuAudio() async {
    final list = _plan!.source.audios;
    final v = await pickTv<int>(
      context,
      title: '音轨选择',
      selected: _audio?.index,
      options: [
        for (final a in list) (a.index, a.label, [a.codec?.toUpperCase(), a.channelLayout, if (a.isDefault) '默认'].whereType<String>().join(' · ')),
      ],
    );
    if (v == null) return;
    final a = list.firstWhere((x) => x.index == v);
    await app.memory.setAudio(_server!.id, _group, language: a.language, index: a.index, title: a.title);
    if (_plan!.method == 'Transcode') {
      await _start(startTicks: durationToTicks(_pos), source: _plan!.source, audio: a, subtitle: _subtitle, keepTracks: true);
    } else {
      _audio = a;
      await _applyTracks();
    }
  }

  Future<void> _menuSubtitle() async {
    final list = _plan!.source.subtitles;
    final v = await pickTv<int>(
      context,
      title: '字幕选择',
      selected: _subtitle?.index ?? -1,
      options: [
        (-1, '关闭字幕', null),
        for (final s in list) (s.index, s.label, [s.codec?.toUpperCase(), if (s.isExternal) '外挂', if (s.isForced) '强制', if (s.isDefault) '默认'].whereType<String>().join(' · ')),
      ],
    );
    if (v == null) return;
    final sub = v < 0 ? null : list.firstWhere((x) => x.index == v);
    await app.memory.setSubtitle(_server!.id, _group, language: sub?.language, index: v, off: sub == null, title: sub?.title, delayMs: _subDelayMs);
    _subtitle = sub;
    if (_plan!.method == 'Transcode' && sub != null && !sub.isTextSubtitleStream) {
      await _start(startTicks: durationToTicks(_pos), source: _plan!.source, audio: _audio, subtitle: sub, keepTracks: true);
    } else if (sub != null && (sub.isExternal || sub.deliveryMethod == 'External' || _plan!.method == 'Transcode')) {
      final fmt = (sub.codec ?? 'srt') == 'subrip' ? 'srt' : (sub.codec ?? 'srt');
      final url = sub.deliveryUrl != null ? _client!.resolve(sub.deliveryUrl!) : _client!.subtitleUrl(_item!.id, _plan!.source.id, sub.index, fmt);
      await _player.setSubtitleTrack(mk.SubtitleTrack.uri(url, title: sub.label, language: sub.language));
    } else {
      await _applyTracks();
    }
  }

  Future<void> _menuSubDelay() async {
    final v = await pickTv<int>(
      context,
      title: '字幕延迟',
      selected: _subDelayMs,
      options: [
        for (final ms in [-5000, -2000, -1000, -500, -200, -100, 0, 100, 200, 500, 1000, 2000, 5000]) (_subDelayMs + (ms == 0 ? 0 : ms), ms == 0 ? '归零' : '${ms > 0 ? '+' : ''}${ms / 1000} 秒', null),
      ],
    );
    if (v == null) return;
    _subDelayMs = v == _subDelayMs ? 0 : v;
    final np = _player.platform;
    if (np is mk.NativePlayer) await np.setProperty('sub-delay', '${_subDelayMs / 1000}');
    if (_subtitle != null) {
      await app.memory.setSubtitle(_server!.id, _group, language: _subtitle!.language, index: _subtitle!.index, title: _subtitle!.title, delayMs: _subDelayMs);
    }
    app.toast('字幕延迟 ${(_subDelayMs / 1000).toStringAsFixed(1)} 秒');
  }

  Future<void> _menuOnlineSub() async {
    if (app.settings.s('sub.assrtToken').isEmpty) {
      app.toast('请先在设置-字幕中填写 ASSRT Token（可用手机扫码配置）', error: true);
      return;
    }
    final q = _item?.isEpisode == true
        ? '${_item!.seriesName ?? ''} S${(_item!.parentIndexNumber ?? 1).toString().padLeft(2, '0')}E${(_item!.indexNumber ?? 1).toString().padLeft(2, '0')}'
        : (_item?.name ?? widget.title ?? '');
    try {
      final list = await widget.svc.assrt.search(q);
      if (!mounted) return;
      if (list.isEmpty) return app.toast('ASSRT 没有找到「$q」的字幕');
      final pick = await pickTv<int>(context, title: '在线字幕：$q', options: [for (final s in list) (s.id, s.title, s.lang)]);
      if (pick == null) return;
      final url = await widget.svc.assrt.downloadUrl(pick);
      if (url == null) return app.toast('获取字幕地址失败', error: true);
      await _player.setSubtitleTrack(mk.SubtitleTrack.uri(url, title: 'ASSRT', language: 'chi'));
      app.toast('已加载在线字幕');
    } catch (e) {
      app.toast('在线字幕失败：$e', error: true);
    }
  }

  Future<void> _menuDanmaku() async {
    final v = await pickTv<String>(
      context,
      title: '弹幕',
      options: [
        ('toggle', _dmOn ? '关闭弹幕' : '显示弹幕', null),
        ('rematch', '重新自动匹配', null),
        ('search', '手动搜索', _item?.seriesName ?? _item?.name),
        ('phone', '扫码搜索', '用手机输入关键词'),
        ('offset', '弹幕延迟', '${_dm.offset.toStringAsFixed(1)} 秒'),
        if (_dmMatch != null) ('info', '弹幕池', '${_dmMatch!.animeTitle} ${_dmMatch!.episodeTitle} · ${_dm.count} 条 · ${_dmMatch!.source ?? ''}'),
        ('settings', '弹幕设置', null),
      ],
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'toggle':
        setState(() => _dmOn = !_dmOn);
        if (!_dmOn) _dm.controller?.clear();
      case 'rematch':
        final r = await DanmakuLoader(app).load(_server!.id, _item!, source: _plan?.source, forceRematch: true);
        if (r == null) {
          app.toast('自动匹配失败，可尝试手动搜索', error: true);
        } else {
          _applyDanmaku(r.$1, r.$2);
        }
      case 'search':
        await _danmakuSearch(_item?.seriesName ?? _item?.name ?? '');
      case 'phone':
        app.toast('请在手机控制页的「弹幕搜索」输入关键词');
        final sub = widget.svc.console.danmakuSearchInput.first.timeout(const Duration(minutes: 3));
        context.push('/phone?purpose=danmaku');
        try {
          final q = await sub;
          if (mounted) {
            context.pop();
            await _danmakuSearch(q);
          }
        } catch (_) {}
      case 'offset':
        final o = await pickTv<double>(
          context,
          title: '弹幕延迟',
          selected: _dm.offset,
          options: [
            for (final x in [-10.0, -5.0, -2.0, -1.0, -0.5, 0.0, 0.5, 1.0, 2.0, 5.0, 10.0]) (x, '${x > 0 ? '+' : ''}$x 秒', null),
          ],
        );
        if (o != null) {
          _dm.offset = o;
          _dm.reset();
        }
      case 'settings':
        await _player.pause();
        if (mounted) await context.push('/settings/s/danmaku');
        if (mounted) setState(() {});
    }
  }

  Future<void> _danmakuSearch(String q) async {
    final src = app.danmakuSources.where((s) => s.enabled).toList();
    if (src.isEmpty) return app.toast('请先在设置中添加弹幕 API', error: true);
    final results = <(DanmakuAnime, String)>[];
    for (final s in src) {
      final api = app.danmakuApi(s);
      try {
        for (final a in await api.searchEpisodes(q)) {
          results.add((a, s.name));
        }
      } catch (_) {
      } finally {
        api.close();
      }
    }
    if (!mounted) return;
    if (results.isEmpty) return app.toast('没有找到「$q」的弹幕', error: true);
    final ai = await pickTv<int>(
      context,
      title: '搜索弹幕：$q',
      options: [for (var i = 0; i < results.length; i++) (i, results[i].$1.title, '${results[i].$1.type ?? ''} · ${results[i].$1.episodes.length} 集 · ${results[i].$2}')],
    );
    if (ai == null || !mounted) return;
    final a = results[ai].$1;
    final guess = (_item?.indexNumber ?? 1) - 1;
    final ei = await pickTv<int>(context, title: a.title, selected: guess.clamp(0, a.episodes.length - 1), options: [for (var i = 0; i < a.episodes.length; i++) (i, a.episodes[i].$2, null)]);
    if (ei == null) return;
    final e = a.episodes[ei];
    final m = DanmakuMatch(episodeId: e.$1, animeId: a.animeId, animeTitle: a.title, episodeTitle: e.$2, type: a.type, source: results[ai].$2);
    final api = app.danmakuApi(src.firstWhere((s) => s.name == m.source));
    try {
      final c = await api.comments(m.episodeId, chConvert: app.settings.i('dm.chConvert'));
      await DanmakuLoader(app).remember(_server!.id, _item!, m);
      _applyDanmaku(m, c);
    } catch (e) {
      app.toast('加载弹幕失败：$e', error: true);
    } finally {
      api.close();
    }
  }

  Future<void> _menuQuality() async {
    final v = await pickTv<int>(
      context,
      title: '转码质量',
      selected: _plan?.method == 'Transcode' ? app.settings.i('player.transcodeBitrate') : -1,
      options: [(-1, '直接播放', '不转码'), for (final o in settingIndexOptions('player.transcodeBitrate')) (o.$1 as int, '转码 ${o.$2}', null)],
    );
    if (v == null) return;
    if (v < 0) {
      _forceTranscode = false;
      await _start(startTicks: durationToTicks(_pos), source: _plan?.source, audio: _audio, subtitle: _subtitle, keepTracks: true);
    } else {
      await app.settings.set('player.transcodeBitrate', v);
      _forceTranscode = true;
      await _start(startTicks: durationToTicks(_pos), source: _plan?.source, audio: _audio, subtitle: _subtitle, keepTracks: true);
    }
  }

  Future<void> _menuEpisodes() async {
    final eps = await _client!.episodes(_item!.seriesId!, seasonId: _item!.seasonId);
    if (!mounted) return;
    final v = await pickTv<String>(context, title: '选集', selected: _item!.id, options: [for (final e in eps) (e.id, '${e.episodeLabel} ${e.name}', e.userData?.played == true ? '已观看' : null)]);
    if (v == null || v == _item!.id || !mounted) return;
    await _reportStopped();
    if (mounted) context.pushReplacement('/player/$v?server=${_server!.id}&t=${DateTime.now().millisecondsSinceEpoch}');
  }

  Future<void> _menuSkipMark() async {
    final secs = _pos.inMilliseconds / 1000;
    final m = widget.svc.introOutro.manual(_server!.id, _item!);
    final v = await pickTv<String>(
      context,
      title: '片头片尾（应用于整部剧）',
      options: [
        ('introEnd', '把当前位置标记为片头结束', formatDuration(_pos)),
        ('introStart', '把当前位置标记为片头开始', null),
        ('outro', '把当前位置标记为片尾开始', formatDuration(_pos)),
        if (m != null) ('clear', '清除手动标记', null),
        ('settings', '跳过设置', null),
      ],
    );
    if (v == null) return;
    final g = _item!.seriesId ?? _item!.id;
    switch (v) {
      case 'introEnd':
        await app.memory.setIntroOutro(_server!.id, g, introStart: m?.introStart ?? 0, introEnd: secs, outroStart: m?.outroStart);
      case 'introStart':
        await app.memory.setIntroOutro(_server!.id, g, introStart: secs, introEnd: m?.introEnd, outroStart: m?.outroStart);
      case 'outro':
        await app.memory.setIntroOutro(_server!.id, g, introStart: m?.introStart, introEnd: m?.introEnd, outroStart: secs);
      case 'clear':
        await app.memory.clearIntroOutro(_server!.id, g);
      case 'settings':
        if (mounted) await context.push('/settings/s/skip');
    }
    final seg = await widget.svc.introOutro.resolve(_server!.id, _item!);
    if (mounted) setState(() => _skip = seg);
    if (v != 'settings') app.toast('已保存');
  }

  Future<void> _showInfo() async {
    final np = _player.platform;
    String? hw, fps, vcodec;
    if (np is mk.NativePlayer) {
      hw = await np.getProperty('hwdec-current').catchError((_) => '');
      fps = await np.getProperty('estimated-vf-fps').catchError((_) => '');
      vcodec = await np.getProperty('video-codec').catchError((_) => '');
    }
    final src = _plan?.source;
    if (!mounted) return;
    await showTvDialog(
      context,
      title: '媒体信息',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in [
            '播放方式：${_plan?.method ?? ''}',
            if (src != null) '版本：${versionLabel(src)}',
            '解码：${hw == null || hw.isEmpty || hw == 'no' ? '软解 sw' : '硬解 $hw'}',
            if (vcodec != null && vcodec.isNotEmpty) '视频编码：$vcodec',
            if (fps != null && fps.isNotEmpty) '帧率：${double.tryParse(fps)?.toStringAsFixed(2) ?? fps}',
            '分辨率：${_player.state.width ?? 0}×${_player.state.height ?? 0}',
            '音轨：${_audio?.label ?? '默认'}',
            '字幕：${_subtitle?.label ?? '关闭'}',
            '缓冲：${formatDuration(_buffer)}',
            if (_dmMatch != null) '弹幕：${_dmMatch!.animeTitle} ${_dmMatch!.episodeTitle}（${_dm.count} 条）',
          ])
            Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(l)),
        ],
      ),
      actions: (c) => [TvButton(label: '知道了', autofocus: true, onPressed: () => Navigator.of(c).pop())],
    );
  }

  // ---------------- build ----------------
  BoxFit get _fit => switch (_resize) {
    'fill' => BoxFit.fill,
    'zoom' => BoxFit.cover,
    _ => BoxFit.contain,
  };
  double? get _aspect => switch (_resize) {
    '16:9' => 16 / 9,
    '4:3' => 4 / 3,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final s = app.settings;
    final poster = s.b('player.posterWhileLoading') && _item != null && _client != null ? _client!.backdrop(_item!) ?? _client!.poster(_item!) : null;
    return BackButtonListener(
      onBackButtonPressed: _onBack,
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: AspectRatio(
                  aspectRatio: _aspect ?? (MediaQuery.of(context).size.aspectRatio),
                  child: mkv.Video(controller: _video, controls: mkv.NoVideoControls, fit: _aspect != null ? BoxFit.fill : _fit, fill: const Color(0xFF000000)),
                ),
              ),
              if (_dmOn)
                Positioned.fill(
                  child: DanmakuLayer(
                    driver: _dm,
                    option: danmakuOption(s, speedFactor: _speed),
                  ),
                ),
              if (!_firstFrame && poster != null && _error == null) Positioned.fill(child: NetImage(poster, headers: _client?.mediaHeaders)),
              if ((_loading || _buffering) && _error == null)
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const ProgressRing(),
                      if (s.s('ui.netSpeed') != 'off') PadTop(10, child: _speedText()),
                    ],
                  ),
                ),
              if (_error != null) _errorView(p),
              if (_skipPrompt != null) Positioned(right: Tv.safeH, bottom: 110, child: _skipButton(p)),
              if (_overlay == _Overlay.controls || _seekPreview != null) _controls(p),
              if (s.b('player.showClock') && _overlay != _Overlay.none)
                Positioned(
                  top: Tv.safeV,
                  right: Tv.safeH,
                  child: Text(DateFormat('HH:mm').format(DateTime.now()), style: context.type.subtitle?.copyWith(color: const Color(0xFFFFFFFF))),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _speedText() => ValueListenableBuilder<double>(
    valueListenable: widget.svc.netSpeed.bytesPerSecond,
    builder: (c, v, _) => Text(v >= 1048576 ? '${(v / 1048576).toStringAsFixed(1)} MB/s' : '${(v / 1024).toStringAsFixed(0)} KB/s', style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 14)),
  );

  Widget _skipButton(Palette p) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
    decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(999)),
    child: Text(switch (_skipPrompt) {
      'intro' => '按确认键跳过片头',
      'outro' => '按确认键跳过片尾',
      _ => '按确认键播放下一集：${_next?.episodeLabel ?? ''}',
    }, style: TextStyle(color: p.onAccent, fontWeight: FontWeight.w700, fontSize: 16)),
  );

  Widget _controls(Palette p) {
    final pos = _seekPreview ?? _pos;
    final total = _dur.inMilliseconds == 0 ? 1 : _dur.inMilliseconds;
    final title = _item == null ? (widget.title ?? '') : (_item!.isEpisode ? '${_item!.seriesName ?? ''} ${_item!.episodeLabel} ${_item!.name}' : _item!.name);
    final scale = switch (app.settings.s('player.statusTextSize')) {
      'small' => .85,
      'large' => 1.2,
      _ => 1.0,
    };
    return Positioned.fill(
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xDD000000), Color(0x00000000)], stops: [0, .45]),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Tv.safeH, Tv.safeV, Tv.safeH, Tv.safeV),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: const Color(0xFFFFFFFF), fontSize: 22 * scale, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(_playing ? FluentIcons.play : FluentIcons.pause, color: const Color(0xFFFFFFFF), size: 16 * scale),
                    const SizedBox(width: 8),
                    Text(
                      '${formatDuration(pos)} / ${formatDuration(_dur)}',
                      style: TextStyle(color: const Color(0xFFFFFFFF), fontSize: 15 * scale, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                    const Spacer(),
                    Text(
                      [if (_speed != 1) '${_speed}x', if (_plan != null) _plan!.method == 'Transcode' ? '转码' : '直接播放', if (_dmMatch != null && _dmOn) '弹幕 ${_dm.count}'].join('  ·  '),
                      style: TextStyle(color: const Color(0xCCFFFFFF), fontSize: 13 * scale),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 6,
                  child: Stack(
                    children: [
                      Container(
                        decoration: BoxDecoration(color: const Color(0x55FFFFFF), borderRadius: BorderRadius.circular(3)),
                      ),
                      FractionallySizedBox(
                        widthFactor: (_buffer.inMilliseconds / total).clamp(0, 1),
                        child: Container(
                          decoration: BoxDecoration(color: const Color(0x88FFFFFF), borderRadius: BorderRadius.circular(3)),
                        ),
                      ),
                      FractionallySizedBox(
                        widthFactor: (pos.inMilliseconds / total).clamp(0, 1),
                        child: Container(
                          decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(3)),
                        ),
                      ),
                      if (_skip?.introEnd != null) _marker(_skip!.introEnd! * 1000 / total),
                      if (_skip?.outroStart != null) _marker(_skip!.outroStart! * 1000 / total),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '左右快退快进  确认暂停/播放  下键打开菜单  返回退出',
                  style: TextStyle(color: const Color(0x99FFFFFF), fontSize: 12 * scale),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _marker(double f) => Align(
    alignment: Alignment(f.clamp(0, 1) * 2 - 1, 0),
    child: Container(width: 3, height: 6, color: Palette.warning),
  );

  Widget _errorView(Palette p) => Center(
    child: Container(
      width: 760,
      padding: const EdgeInsets.all(Tv.gapLarge),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(Tv.radius)),
      child: FocusScope(
        autofocus: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('播放失败', style: context.type.subtitle),
            const SizedBox(height: 8),
            Text(_error!, maxLines: 3, overflow: TextOverflow.ellipsis, style: context.type.body),
            if (_errorDetail != null && _errorDetail!.isNotEmpty)
              PadTop(
                8,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  // Focusable so the remote can scroll through the whole log.
                  child: _ErrorDetail(text: _errorDetail!),
                ),
              ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (!_isDlna) TvButton(label: '重试播放', autofocus: true, primary: true, onPressed: () => _retry()),
                if (!_isDlna && _plan?.method != 'Transcode') TvButton(label: '转码播放', onPressed: () => _retry(transcode: true)),
                if (_server?.backupRoutes.isNotEmpty == true)
                  TvButton(
                    label: '切换线路',
                    onPressed: () async {
                      setState(() => _overlay = _Overlay.menu);
                      final routes = _server!.backupRoutes;
                      final v = await pickTv<String>(context, title: '切换线路', options: [('', '主线路', null), for (final b in routes) (b.id, b.alias, b.endpoint.display)]);
                      if (v != null) {
                        await app.switchRoute(_server!, v.isEmpty ? null : v);
                        _server = app.servers.byId(_server!.id);
                        if (_ownClient) _client?.close();
                        _client = app.clientFor(_server!);
                        _ownClient = true;
                        await _retry();
                      }
                      if (mounted) setState(() => _overlay = _Overlay.none);
                    },
                  ),
                TvButton(label: '返回详情', autofocus: _isDlna, onPressed: () => context.pop()),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// Options of a choice setting as (value, label) pairs.
List<(Object, String)> settingIndexOptions(String key) => [for (final o in st.settingIndex[key]!.options) (o.value, o.label)];

class _ErrorDetail extends StatefulWidget {
  const _ErrorDetail({required this.text});
  final String text;
  @override
  State<_ErrorDetail> createState() => _ErrorDetailState();
}

class _ErrorDetailState extends State<_ErrorDetail> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return TvFocusable(
      scale: 1,
      onKey: (n, e) {
        if (e is KeyUpEvent || !_scroll.hasClients) return KeyEventResult.ignored;
        final k = e.logicalKey;
        final d = k == LogicalKeyboardKey.arrowDown ? 60.0 : (k == LogicalKeyboardKey.arrowUp ? -60.0 : 0.0);
        if (d == 0) return KeyEventResult.ignored;
        final t = (_scroll.offset + d).clamp(0.0, _scroll.position.maxScrollExtent);
        if (t == _scroll.offset) return KeyEventResult.ignored;
        _scroll.jumpTo(t);
        return KeyEventResult.handled;
      },
      builder: (c, f) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: p.bg,
          borderRadius: BorderRadius.circular(Tv.radius - 2),
          border: Border.all(color: f ? p.focus : p.stroke, width: f ? 2 : 1),
        ),
        child: SingleChildScrollView(
          controller: _scroll,
          child: SelectableText(widget.text, style: context.type.caption?.copyWith(fontFamily: 'monospace', height: 1.4)),
        ),
      ),
    );
  }
}
