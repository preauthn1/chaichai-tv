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
import '../../app/redaction.dart';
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
  const PlayerPage({required this.app, required this.svc, required this.itemId, this.serverId, this.mediaSourceId, this.startTicks, this.directUrl, this.title, this.entryId, super.key});
  final AppState app;
  final Services svc;
  final String itemId;
  final String? serverId, mediaSourceId, directUrl, title, entryId;
  final int? startTicks;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

enum _Overlay { none, controls, menu }

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  late final mk.Player _player;
  late final mkv.VideoController _video;
  final _dm = DanmakuDriver();
  final _subs = <StreamSubscription>[];
  ServerConfig? _server;
  EmbyClient? _client;
  late final bool _monitorSpeed;
  Media3Engine? _media3;
  bool _background = false, _leaving = false;
  int _generation = 0;

  MediaItem? _item;
  PlaybackPlan? _plan;
  MediaStream? _audio, _subtitle;
  String? _error, _errorDetail;
  RelayHandle? _relay;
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

  String _resize = 'fit';
  int _attempt = 0;
  bool? _forceTranscode;
  bool _reporting = false;
  bool _stoppedReported = false;
  Duration? _seekPreview;
  Timer? _seekCommit;

  late final AppState app = widget.app;
  late final Services _services = widget.svc;
  bool get _isDlna => widget.directUrl != null;
  bool get _cast => _isDlna && widget.itemId == 'dlna';
  bool _finishAfterOverlay = false;
  Future<void> _castControl(String action, int? value) async {
    if (_leaving || !mounted) return;
    switch (action) {
      case 'Play':
        if (!_background) await _player.play();
      case 'Pause':
        await _player.pause();
      case 'Stop':
        _services.dlna.disconnected();
        await _player.stop();
        if (mounted && !_leaving) await _onCompleted();
      case 'SetVolume':
        await _player.setVolume(value!.toDouble());
    }
  }

  static int _awakePlayers = 0;
  @override
  void initState() {
    super.initState();
    _awakePlayers++;
    WidgetsBinding.instance.addObserver(this);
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
          // Android's auto-safe list only allows mediacodec-copy, which copies every frame
          // through the CPU and cannot keep up with 4K. Prefer zero-copy, fall back to copy.
          _ => 'mediacodec,mediacodec-copy',
        },
        androidAttachSurfaceAfterVideoParameters: false,
      ),
    );
    if (_cast) _services.dlna.control = _castControl;
    _subs.addAll([
      _player.stream.position.listen((p) {
        _pos = p;
        if (_cast) _services.dlna.position = p;
      }),
      _player.stream.duration.listen((d) {
        if (_cast) _services.dlna.duration = d;
        setState(() => _dur = d);
      }),
      _player.stream.buffer.listen((b) => _buffer = b),
      _player.stream.playing.listen((p) {
        if (_cast) _services.dlna.playbackState(p);
        setState(() => _playing = p);
      }),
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
          _mpvLog.add(redactCredentials('[${l.prefix}] ${l.text}').characters.take(500).toString());
          if (_mpvLog.length > 40) _mpvLog.removeAt(0);
        }
      }),
    ]);
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) => _onTick());
    _monitorSpeed = s.s('ui.netSpeed') != 'off';
    if (_monitorSpeed) _services.netSpeed.acquire();
    unawaited(_init());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _background = false;
      unawaited(WakelockPlus.enable());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.detached) {
      if (_background) return;
      _background = true;
      if (_item != null && _plan != null) {
        unawaited(app.settings.setBlob('player.checkpoint', {'item': _item!.id, 'server': _server!.id, 'entry': widget.entryId, 'ticks': durationToTicks(_pos)}));
      }
      _cancelHold();
      unawaited(_player.pause());
      unawaited(WakelockPlus.disable());
      if (_plan != null) {
        unawaited(_client?.reportProgress({..._progressBody(event: 'Pause'), 'IsPaused': true}).catchError((_) {}));
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _leaving = true;
    _generation++;
    if (_cast && _services.dlna.control == _castControl) _services.dlna.disconnected();
    _media3?.cancel();
    _holdTimer?.cancel();
    final client = _client;
    if (_media3 == null) unawaited(_reportStopped().whenComplete(() => client?.close()));
    for (final s in _subs) {
      s.cancel();
    }
    _hideTimer?.cancel();
    _tick?.cancel();
    _report?.cancel();
    _seekCommit?.cancel();
    _promptTimer?.cancel();
    unawaited(_player.dispose());
    unawaited(_relay?.close());
    if (_monitorSpeed) _services.netSpeed.release();
    if (--_awakePlayers == 0) unawaited(WakelockPlus.disable());
    super.dispose();
  }

  Future<void> _init() async {
    try {
      if (_isDlna) {
        await _openUrl(widget.directUrl!, const {}, Duration.zero);
        if (mounted) setState(() => _loading = false);
        return;
      }
      _server = widget.serverId == null ? app.servers.active : app.servers.byId(widget.serverId!);
      if (_server == null) return _fail('找不到服务器');
      _client ??= app.clientFor(_server!);
      final preloaded = app.preloadedEpisode;
      final item = preloaded != null && app.preloadServer == _server!.id && preloaded.id == widget.itemId ? preloaded : await _client!.item(widget.itemId);
      if (!mounted || _leaving) return;
      app.preloadedEpisode = null;
      _item = item;
      var start = widget.startTicks ?? item.userData?.playbackPositionTicks ?? 0;
      final checkpoint = app.settings.blob<Map>('player.checkpoint');
      final restored = widget.entryId != null && checkpoint?['entry'] == widget.entryId && checkpoint?['server'] == _server!.id && checkpoint?['item'] == item.id && checkpoint?['ticks'] is int;
      if (restored) start = checkpoint!['ticks'] as int;
      final resume = restored ? 'auto' : app.settings.s('player.resumePrompt');
      if (resume == 'start') start = 0;
      if (resume == 'ask' && start > 0) {
        final choice = await pickTv<bool>(context, title: '播放进度', selected: true, options: [(true, '继续播放', formatDuration(ticksToDuration(start))), (false, '从头播放', null)]);
        if (!mounted) return;
        if (choice == null) {
          context.pop();
          return;
        }
        if (!choice) start = 0;
      }
      if (app.settings.s('player.engine') == 'media3' && Media3Engine.supported && _client!.proxy == null) {
        // Hand over to the native Media3 Activity and close this page.
        _media3 = Media3Engine(app);
        final nativeClient = _client!;
        try {
          await _media3!.play(nativeClient, item, startTicks: start, sourceId: widget.mediaSourceId);
        } finally {
          _media3 = null;
          if (!mounted || _leaving) nativeClient.close();
        }
        if (mounted && !_leaving && ModalRoute.of(context)?.isCurrent == true) context.pop();
        return;
      }
      if (app.settings.s('player.engine') == 'media3' && _client!.proxy != null) app.toast('使用 MPV 通过所选代理播放');
      await _start(startTicks: start);
      if (mounted && !_leaving) unawaited(_loadExtras());
    } catch (e) {
      _fail('$e', detail: e is EmbyException ? '请求URL: ${e.url ?? ''}\n状态码: ${e.status ?? '-'}' : null);
    }
  }

  String get _group => _item?.seriesId ?? _item?.id ?? widget.itemId;

  Future<void> _start({required int startTicks, MediaSource? source, MediaStream? audio, MediaStream? subtitle, bool keepTracks = false}) async {
    if (!mounted || _leaving) return;
    final gen = ++_generation;
    await _reportStopped();
    if (!mounted || gen != _generation) return;
    final item = _item!;
    final s = app.settings;
    final sid = _server!.id;
    setState(() {
      _loading = true;
      _error = null;
      _firstFrame = false;
    });
    final src = source ?? (item.mediaSources.isEmpty ? MediaSource({}) : pickVersion(item.mediaSources, s, app.memory, sid, _group, preferId: widget.mediaSourceId));
    final a = keepTracks ? audio : (audio ?? pickAudio(src, s, app.memory, sid, _group));
    final sub = keepTracks ? subtitle : (subtitle ?? pickSubtitle(src, s, app.memory, sid, _group, a));
    final plan = await resolvePlayback(_client!, item, s, source: src, audio: a, subtitle: sub, startTicks: startTicks, forceTranscode: _forceTranscode);
    if (!mounted || gen != _generation || _leaving) {
      final live = plan.source.liveStreamId;
      if (live != null) await _client?.closeLiveStream(live).catchError((_) {});
      return;
    }
    _plan = plan;
    _stoppedReported = false;
    _audio = a;
    _subtitle = sub;
    final rememberedSub = app.memory.subtitle(sid, _group);
    if (rememberedSub != null && rememberedSub['delayMs'] is num) _subDelayMs = (rememberedSub['delayMs'] as num).toInt();
    await _openUrl(plan.url, plan.headers, ticksToDuration(startTicks));
    if (!mounted || gen != _generation || _leaving) return;
    await _applyTracks();
    if (!mounted || gen != _generation || _leaving) return;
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
      final font = _services.fonts.selectedPath;
      if (font != null) {
        await np.setProperty('sub-fonts-dir', _services.fonts.dir);
        await np.setProperty('sub-font', _services.fonts.selectedName ?? '');
      }
      // Local proxy so mpv's own HTTP requests follow the app's network setting.
      // mpv cannot answer mihomo's 407 challenge (no realm), so credentials are added by a
      // loopback relay that follows media redirects using the selected upstream.
      final proxy = _server == null ? app.proxyForHost(Uri.parse(url).host, media: true) : app.proxyForServer(_server!);
      await _relay?.close();
      _relay = null;
      if (!mounted || _leaving) return;
      if (proxy != null) {
        if (proxy.port == 0) throw StateError('所选代理未就绪，请先启动代理再重试');
        final relay = await MediaProxyRelay.spawn(proxy);
        if (!mounted || _leaving) {
          await relay.close();
          return;
        }
        _relay = relay;
        await np.setProperty('http-proxy', _relay!.url);
      } else {
        await np.setProperty('http-proxy', '');
      }
      // mpv's TLS (FFmpeg + mbedTLS) cannot see Android's certificate store: with
      // verification on and no CA file every https stream fails. Hand it the CAs Android
      // trusts. If that export is unavailable, keep mpv's previous behaviour (no verify)
      // rather than making all https playback fail.
      var verify = !(_server?.trustAllCerts == true && _client?.ownsUrl(Uri.parse(url)) == true);
      if (verify) {
        final ca = await caBundlePath();
        if (ca != null) {
          await np.setProperty('tls-ca-file', ca);
        } else {
          verify = false;
        }
      }
      await np.setProperty('tls-verify', verify ? 'yes' : 'no');
      await np.setProperty('network-timeout', '30');
      // HTTPS servers behind CDNs: let mpv reconnect instead of failing on a dropped range.
      await np.setProperty('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5');
    }
    // Properties above (proxy, TLS) must be in place before the stream is opened.
    if (!mounted || _leaving) return;
    await _player.open(
      mk.Media(url, httpHeaders: headers, start: start > Duration.zero ? start : null),
      play: !_background,
    );
    if (!mounted || _leaving) return;
    if (_background) await _player.pause();
    if (_cast) await _player.setVolume(_services.dlna.volume.toDouble());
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
    if (!mounted || _leaving) return;
    final tracks = _player.state.tracks;
    if (_audio != null) {
      final ai = src.audios.indexWhere((s) => s.index == _audio!.index);
      final real = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
      if (ai >= 0 && ai < real.length) await _player.setAudioTrack(real[ai]);
    }
    if (_subtitle == null) {
      await _player.setSubtitleTrack(mk.SubtitleTrack.no());
    } else if (!_subtitle!.isExternal) {
      final internal = src.subtitles.where((s) => !s.isExternal).toList();
      final si = internal.indexWhere((s) => s.index == _subtitle!.index);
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
    if (!mounted || _leaving) return;
    if (app.settings.b('sub.autoOnline') && app.settings.s('sub.assrtToken').isNotEmpty && _plan?.source.subtitles.isEmpty == true) {
      await _menuOnlineSub(automatic: true);
      if (!mounted || _leaving) return;
    }
    // Skip segments
    final seg = await _services.introOutro.resolve(sid, item);
    if (mounted) setState(() => _skip = seg);
    // Next episode
    if (item.isEpisode && item.seriesId != null) {
      try {
        final eps = await _client!.episodes(item.seriesId!);
        final i = eps.indexWhere((e) => e.id == item.id);
        if (!mounted || _leaving) return;
        if (i >= 0 && i + 1 < eps.length) {
          _next = eps[i + 1];
          if (app.settings.b('player.preloadNext')) {
            final full = await _client!.item(_next!.id);
            if (!mounted || _leaving) return;
            app.preloadServer = sid;
            app.preloadedEpisode = full;
          }
        }
      } catch (_) {}
    }
    if (!mounted || _leaving) return;
    // Trakt cloud progress prompt
    unawaited(
      _services.trakt
          .compareProgress(item, _pos)
          .then((cloud) async {
            if (cloud == null || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
            if (await confirmTv(context, 'Trakt 云端进度', '云端记录播放到 ${formatDuration(cloud)}，是否跳转？', ok: '跳转播放') && mounted) await _player.seek(cloud);
          })
          .catchError((_) {}),
    );
  }

  void _applyDanmaku(DanmakuMatch m, List<DanmakuComment> all) {
    if (!mounted) return;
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

  Timer? _promptTimer;
  int _lastControlSecond = -1;

  void _onTick() {
    if (!mounted) return;
    final secs = _pos.inMilliseconds / 1000;
    if (_background || _leaving) return;
    if (_finishAfterOverlay && ModalRoute.of(context)?.isCurrent == true) {
      unawaited(_onCompleted());
      return;
    }
    if (_dmOn) _dm.tick(secs, playing: _playing && !_buffering);
    final s = app.settings;
    final sk = _skip;
    if (sk != null && _playing) {
      if (s.b('skip.intro') && sk.hasIntro && !_introPrompted && secs >= (sk.introStart ?? 0) && secs < sk.introEnd! - 1) {
        _introPrompted = true;
        if (s.b('skip.introConfirm')) {
          setState(() => _skipPrompt = 'intro');
          _promptTimer?.cancel();
          _promptTimer = Timer(Duration(seconds: s.i('skip.promptSec').clamp(3, 30)), () {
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
    if (_overlay == _Overlay.controls && _lastControlSecond != _pos.inSeconds) {
      _lastControlSecond = _pos.inSeconds;
      setState(() {});
    }
  }

  Future<void> _onCompleted({bool explicitNext = false}) async {
    if (_leaving || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      _finishAfterOverlay = true;
      return;
    }
    _finishAfterOverlay = false;
    _leaving = true;
    if (_item != null && _progress >= 90) unawaited(_services.trakt.addHistory(_item!).catchError((_) {}));
    await _reportStopped();
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (_next != null && (explicitNext || app.settings.b('player.autoNext'))) {
      final n = _next!;
      context.pushReplacement('/player/${n.id}?server=${_server!.id}&start=0&t=${DateTime.now().millisecondsSinceEpoch}');
    } else if (mounted) {
      context.pop();
    }
  }

  // The controls clock rebuilds this State every second; reuse the identical video subtree so
  // the texture widget is not reconciled and repaints stay inside their own layer.
  Widget? _videoCache;
  Object? _videoCacheKey;
  Widget _videoLayer(double screenAspect) {
    final key = (_aspect ?? screenAspect, _aspect != null ? BoxFit.fill : _fit);
    if (_videoCache != null && _videoCacheKey == key) return _videoCache!;
    _videoCacheKey = key;
    return _videoCache = RepaintBoundary(
      child: Center(
        child: AspectRatio(
          aspectRatio: key.$1,
          child: mkv.Video(wakelock: false, controller: _video, controls: mkv.NoVideoControls, fit: key.$2, fill: const Color(0xFF000000)),
        ),
      ),
    );
  }

  bool _relayRebuilt = false;

  void _onError(String e) {
    if (!mounted || _leaving || _error != null) return;
    // The local relay itself refused (it died): rebuild it once and resume transparently.
    final relayPort = _relay == null ? null : Uri.parse(_relay!.url).port;
    if (relayPort != null && !_relayRebuilt && e.contains('127.0.0.1:$relayPort') && e.contains('refused')) {
      _relayRebuilt = true;
      unawaited(_retry());
      return;
    }
    if (!_isDlna && _firstFrame && _attempt == 0) {
      // Transient mid-playback error: one silent retry from the current position.
      _attempt++;
      unawaited(_retry());
      return;
    }
    final via = _relay != null ? '经由代理（${app.settings.s('net.mode') == 'mihomo' ? 'mihomo 节点' : '自定义代理'}）' : '直连';
    final codec = (_audio?.codec ?? '').toLowerCase();
    final v = _plan?.source.video;
    final hints = [
      if (unsupportedAudioCodecs.contains(codec) && !app.settings.b('decoder.audioPassthrough')) '当前音轨是 ${codec.toUpperCase()}，播放器不能解码：请换一条 AC3/EAC3 音轨，或开启「音频直通」交给功放',
      if ((v?.height ?? 0) >= 2000 && app.settings.s('decoder.mode') == 'sw') '4K 片源无法软解，请把「视频解码」改为自动或硬解直连',
      if ((v?.height ?? 0) >= 2000 && _plan?.method != 'Transcode') '若电视不支持该编码（如 4K HEVC 10bit / AV1），可选「转码播放」',
    ];
    _fail(
      hints.isEmpty ? '播放失败：$e' : '播放失败：${hints.first}',
      detail: [
        ...hints.skip(1),
        'mpv: $e',
        if (_plan != null) '方法: ${_plan!.method} · $via',
        if (_plan != null) '地址: ${redactCredentials(_plan!.url)}',
        if (_mpvLog.isNotEmpty) '播放器日志:\n${_mpvLog.join('\n')}',
      ].join('\n'),
    );
  }

  void _fail(String msg, {String? detail}) {
    if (!mounted) return;
    setState(() {
      _cancelHold();
      _overlay = _Overlay.none;
      _skipPrompt = null;
      _error = redactCredentials(msg);
      _errorDetail = detail == null ? null : redactCredentials(detail);
      _loading = false;
    });
  }

  Future<void> _retry({bool transcode = false}) async {
    if (transcode) _forceTranscode = true;
    if (_item == null) {
      setState(() {
        _error = null;
        _loading = true;
      });
      return _init();
    }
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
    final gen = _generation;
    if (_client == null || _item == null) return;
    try {
      await _client!.reportStart(_progressBody());
    } catch (_) {}
    _report?.cancel();
    if (!mounted || _leaving || _stoppedReported || gen != _generation) return;
    _report = Timer.periodic(Duration(seconds: app.settings.i('player.reportInterval')), (_) async {
      if (_background || _reporting || _stoppedReported) return;
      _reporting = true;
      try {
        await _client!.reportProgress(_progressBody(event: 'TimeUpdate'));
      } catch (_) {
      } finally {
        _reporting = false;
      }
    });
    unawaited(_services.trakt.scrobble(_item!, 'start', _progress).catchError((_) {}));
  }

  double get _progress => _dur.inMilliseconds == 0 ? 0 : (_pos.inMilliseconds / _dur.inMilliseconds * 100).clamp(0, 100);

  Future<void>? _stopping;
  Future<void> _reportStopped() => _stopping ??= _finishSession().whenComplete(() {
    _stopping = null;
  });

  Future<void> _finishSession() async {
    if (_stoppedReported || _client == null || _item == null || _plan == null) return;
    _stoppedReported = true;
    _report?.cancel();
    final body = _progressBody();
    final client = _client!;
    final liveId = _plan!.source.liveStreamId;
    final state = app;
    final trakt = _services.trakt;
    final item = _item!;
    final progress = _progress;
    try {
      await client.reportStopped(body);
    } catch (_) {}
    if (liveId != null) await client.closeLiveStream(liveId).catchError((_) {});
    unawaited(trakt.scrobble(item, 'stop', progress).catchError((_) {}));
    state.homeCache.clear();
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
    if (_dur > Duration.zero && t > _dur) t = _dur;
    setState(() => _seekPreview = t);
    _showControls();
    _seekCommit?.cancel();
    _seekCommit = Timer(const Duration(milliseconds: 650), () async {
      final target = _seekPreview;
      if (target == null) return;
      await _player.seek(target);
      _dm.reset();
      if (mounted && _seekPreview == target) setState(() => _seekPreview = null);
    });
  }

  bool _holdSpeed = false;
  Timer? _holdTimer;

  LogicalKeyboardKey? _okDown;
  String? _promptAtDown;
  Duration? _lastSeekEvent;

  void _cancelHold() {
    _okDown = null;
    _holdTimer?.cancel();
    if (_holdSpeed) {
      _holdSpeed = false;
      unawaited(_player.setRate(_speed));
    }
  }

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    final key = e.logicalKey;
    if (_loading || _error != null || _overlay == _Overlay.menu || _leaving) return KeyEventResult.ignored;
    if ({LogicalKeyboardKey.select, LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.gameButtonA}.contains(key)) {
      if (e is KeyDownEvent && _okDown == null) {
        _okDown = key;
        _promptAtDown = _skipPrompt;
        final hold = app.settings.d('player.holdSpeed');
        if (_skipPrompt == null && hold > 1) {
          _holdTimer = Timer(const Duration(milliseconds: 450), () {
            _holdSpeed = true;
            unawaited(_player.setRate(hold));
          });
        }
      } else if (e is KeyUpEvent && _okDown == key) {
        final short = !_holdSpeed && _promptAtDown == _skipPrompt;
        _cancelHold();
        if (short && _skipPrompt != null) {
          _acceptSkip();
        } else if (short) {
          unawaited(_player.playOrPause());
          _showControls();
        }
      }
      return KeyEventResult.handled;
    }
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final step = app.settings.i('player.seekStep');
    final repeat = e is KeyRepeatEvent;
    if ([LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.mediaRewind, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.mediaFastForward].contains(k)) {
      if (!repeat || _lastSeekEvent == null || e.timeStamp - _lastSeekEvent! >= const Duration(milliseconds: 220)) {
        _lastSeekEvent = e.timeStamp;
        final dir = k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind ? -1 : 1;
        _seekBy(dir * step * (repeat ? 3 : 1));
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlayPause || k == LogicalKeyboardKey.space) {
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
      if (!repeat) unawaited(_onCompleted(explicitNext: true));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<bool> _onBack() async {
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    _cancelHold();
    if (_skipPrompt != null) {
      setState(() => _skipPrompt = null);
      return true;
    }
    if (_overlay == _Overlay.controls || _seekPreview != null) {
      _seekCommit?.cancel();
      _seekPreview = null;
      setState(() => _overlay = _Overlay.none);
      return true;
    }
    if (!_leaving) {
      _leaving = true;
      context.pop();
    }
    return true;
  }

  void _acceptSkip() {
    final p = _skipPrompt;
    setState(() => _skipPrompt = null);
    if (p == 'intro' && _skip?.introEnd != null) {
      _player.seek(Duration(milliseconds: (_skip!.introEnd! * 1000).round()));
      _dm.reset();
    } else if (p == 'outro' || p == 'next') {
      unawaited(_onCompleted(explicitNext: true));
    }
  }

  // ---------------- menus ----------------
  Future<void> _openMenu() async {
    _cancelHold();
    setState(() => _overlay = _Overlay.menu);
    try {
      final r = await pickTv<String>(
        context,
        title: '播放菜单',
        options: [
          ('speed', '倍速', '${_speed}x'),
          if (_item != null && _item!.mediaSources.length > 1) ('version', '版本选择', _plan == null ? null : versionLabel(_plan!.source)),
          if ((_plan?.source.audios.length ?? 0) > 0) ('audio', '音轨选择', _audio?.label),
          if (_plan != null) ('subtitle', '字幕选择', _subtitle?.label ?? '关闭'),
          ('subdelay', '字幕延迟', '${(_subDelayMs / 1000).toStringAsFixed(1)} 秒'),
          ('onlinesub', '在线字幕', 'ASSRT 搜索'),
          if (_item != null) ('danmaku', '弹幕', _dmMatch == null ? (_dmOn ? '未匹配' : '已关闭') : '${_dmOn ? '开' : '关'} · ${_dm.count} 条'),
          ('resize', '画面比例', _resizeLabel(_resize)),
          if (_plan != null) ('quality', '转码质量', _plan?.method == 'Transcode' ? '转码中' : '直接播放'),
          if (_item?.isEpisode == true) ('episodes', '选集', null),
          if (_item != null) ('skipmark', '片头片尾', _skip == null ? '未标记' : _skip!.source),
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
            final server = app.servers.byId(_server!.id);
            if (server == null) return _fail('找不到服务器');
            _server = server;
            await _reportStopped();
            if (!mounted) return;
            _client?.close();
            _client = app.clientFor(_server!);
            await _retry();
          }
        case 'info':
          await _showInfo();
        case 'restart':
          await _player.seek(Duration.zero);
          _dm.reset();
          _introPrompted = _outroPrompted = _nextPrompted = false;
      }
    } catch (e) {
      _fail('$e');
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
    if (_plan!.method == 'Transcode') {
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

  Future<void> _menuOnlineSub({bool automatic = false}) async {
    if (app.settings.s('sub.assrtToken').isEmpty) {
      app.toast('请先在设置-字幕中填写 ASSRT Token（可用手机扫码配置）', error: true);
      return;
    }
    final q = _item?.isEpisode == true
        ? '${_item!.seriesName ?? ''} S${(_item!.parentIndexNumber ?? 1).toString().padLeft(2, '0')}E${(_item!.indexNumber ?? 1).toString().padLeft(2, '0')}'
        : (_item?.name ?? widget.title ?? '');
    try {
      final list = await _services.assrt.search(q);
      if (!mounted) return;
      if (list.isEmpty) return app.toast('ASSRT 没有找到「$q」的字幕');
      final pick = automatic ? list.first.id : await pickTv<int>(context, title: '在线字幕：$q', options: [for (final s in list) (s.id, s.title, s.lang)]);
      if (pick == null) return;
      final url = await _services.assrt.downloadUrl(pick);
      if (!mounted || _leaving) return;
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
        final q = await context.push<String>('/phone?purpose=danmaku');
        if (q != null && mounted) await _danmakuSearch(q);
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
    if (a.episodes.isEmpty) return app.toast('该作品暂无弹幕分集');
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
    final m = _services.introOutro.manual(_server!.id, _item!);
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
    final seg = await _services.introOutro.resolve(_server!.id, _item!);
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
      readOnlyBody: true,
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
        onFocusChange: (focus) {
          if (!focus) _cancelHold();
        },
        onKeyEvent: _onKey,
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _videoLayer(MediaQuery.sizeOf(context).aspectRatio),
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
              if (_skipPrompt != null) Positioned(right: Tv.overscan(context).right, bottom: Tv.overscan(context).bottom + 83, child: _skipButton(p)),
              if (_overlay == _Overlay.controls || _seekPreview != null) _controls(p),
              if (s.b('player.showClock') && _overlay != _Overlay.none)
                Positioned(
                  top: Tv.overscan(context).top,
                  right: Tv.overscan(context).right,
                  child: Text(DateFormat('HH:mm').format(DateTime.now()), style: context.type.subtitle?.copyWith(color: const Color(0xFFFFFFFF))),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _speedText() => ValueListenableBuilder<double>(
    valueListenable: _services.netSpeed.bytesPerSecond,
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
            padding: Tv.overscan(context),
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
                      style: TextStyle(color: const Color(0xFFFFFFFF), fontSize: (15 * scale).clamp(14, 20), fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                    const Spacer(),
                    Text(
                      [if (_speed != 1) '${_speed}x', if (_plan != null) _plan!.method == 'Transcode' ? '转码' : '直接播放', if (_dmMatch != null && _dmOn) '弹幕 ${_dm.count}'].join('  ·  '),
                      style: TextStyle(color: const Color(0xCCFFFFFF), fontSize: (14 * scale).clamp(14, 20)),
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
                  style: TextStyle(color: const Color(0x99FFFFFF), fontSize: (14 * scale).clamp(14, 20)),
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
            PadTop(
              8,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                // Focusable so the remote can scroll through the whole log.
                child: TvScrollableBody(
                  child: Text([_error!, if (_errorDetail?.isNotEmpty == true) _errorDetail!].join('\n'), style: context.type.caption?.copyWith(fontFamily: 'monospace', height: 1.4)),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                TvButton(label: '重试播放', autofocus: true, primary: true, onPressed: () => _retry()),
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
                        final server = app.servers.byId(_server!.id);
                        if (server == null) return _fail('找不到服务器');
                        _server = server;
                        await _reportStopped();
                        if (!mounted) return;
                        _client?.close();
                        _client = app.clientFor(_server!);
                        await _retry();
                      }
                      if (mounted) setState(() => _overlay = _Overlay.none);
                    },
                  ),
                TvButton(label: '返回详情', onPressed: () => context.pop()),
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
