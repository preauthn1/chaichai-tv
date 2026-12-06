import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import '../../data/store/memory_store.dart';
import '../../data/store/settings.dart';

/// Device profile sent with PlaybackInfo (same capability set as the reference app:
/// mpv/ffmpeg direct-plays nearly everything; HLS/TS transcode fallback).
/// The bundled libmpv (media_kit Android build) has no TrueHD/MLP audio decoder and no PGS
/// subtitle decoder. TrueHD only plays when passed through to an AV receiver.
const unsupportedAudioCodecs = {'truehd', 'mlp'};
const unsupportedSubtitleCodecs = {'pgssub', 'pgs', 'hdmv_pgs_subtitle'};

bool audioPlayable(MediaStream a, {required bool passthrough}) => passthrough || !unsupportedAudioCodecs.contains((a.codec ?? '').toLowerCase());

Map<String, dynamic> deviceProfile({int maxBitrate = 200000000, bool passthrough = false}) => {
  'MaxStaticBitrate': maxBitrate,
  'MaxStreamingBitrate': maxBitrate,
  'MusicStreamingTranscodingBitrate': 320000,
  'DirectPlayProfiles': [
    {
      'Type': 'Video',
      'Container': 'mov,mp4,mkv,webm,avi,flv,m4v,ts,m2ts,mpegts,wmv,asf,3gp,ogv,rmvb,iso,vob',
      'VideoCodec': 'h264,hevc,hev1,vp8,vp9,av1,mpeg4,mpeg2video,vc1,msmpeg4v3',
      'AudioCodec': 'aac,mp3,ac3,eac3,flac,opus,vorbis,dts,dca,wav,pcm,alac,mp2${passthrough ? ',truehd' : ''}',
    },
    {'Type': 'Audio'},
  ],
  'TranscodingProfiles': [
    {'Type': 'Video', 'Container': 'ts', 'VideoCodec': 'h264,hevc', 'AudioCodec': 'aac,mp3,ac3,eac3', 'Protocol': 'hls', 'Context': 'Streaming', 'MinSegments': 1, 'BreakOnNonKeyFrames': true},
    {'Type': 'Audio', 'Container': 'mp3', 'AudioCodec': 'mp3', 'Protocol': 'http', 'Context': 'Streaming'},
  ],
  'ContainerProfiles': [],
  'CodecProfiles': [],
  'ResponseProfiles': [
    {'Type': 'Video', 'Container': 'm4v', 'MimeType': 'video/mp4'},
  ],
  'SubtitleProfiles': [
    for (final f in ['ass', 'ssa', 'subrip', 'srt', 'sub', 'dvdsub', 'vtt', 'webvtt']) {'Format': f, 'Method': 'Embed'},
    for (final f in ['subrip', 'srt', 'sub', 'ass', 'ssa', 'vtt']) {'Format': f, 'Method': 'External'},
  ],
};

/// Resolved playback plan for a single attempt.
class PlaybackPlan {
  PlaybackPlan({required this.url, required this.source, required this.method, required this.playSessionId, required this.headers, this.externalSubs = const []});
  final String url;
  final MediaSource source;
  final String method; // DirectPlay | DirectStream | Transcode | Strm
  final String? playSessionId;
  final Map<String, String> headers;
  final List<(String url, String title, String? lang)> externalSubs;
}

/// Sort/score media versions according to the "视频版本优先" setting.
List<MediaSource> sortVersions(List<MediaSource> sources, Settings s) {
  final mode = s.s('prio.video');
  final maxRes = s.i('prio.maxResolution');
  int h(MediaSource m) => m.video?.height ?? 0;
  final list = List.of(sources);
  if (mode == 'first') return list;
  int score(MediaSource m) {
    var v = 0;
    final height = h(m);
    final allowed = maxRes == 0 || height <= maxRes + 40;
    if (!allowed) v -= 1 << 30;
    switch (mode) {
      case 'resolution':
        v += height * 1000 + ((m.bitrate ?? 0) ~/ 100000);
      case 'bitrate':
        v += (m.bitrate ?? 0) ~/ 1000;
      case 'size':
        v -= (m.size ?? 0) ~/ (1 << 20);
      case 'hdr':
        v += (m.video?.isHdr == true ? 1 << 20 : 0) + height;
      case 'sdr':
        v += (m.video?.isHdr == true ? 0 : 1 << 20) + height;
    }
    return v;
  }

  list.sort((a, b) => score(b).compareTo(score(a)));
  return list;
}

/// A short stable descriptor used to remember a chosen version across episodes.
String versionDescriptor(MediaSource m) {
  final v = m.video;
  return [resolutionBucket(v?.height), v?.codec ?? '', v?.isHdr == true ? 'hdr' : 'sdr', m.container ?? ''].join('|');
}

String resolutionBucket(int? h) {
  final x = h ?? 0;
  if (x >= 2000) return '2160';
  if (x >= 1000) return '1080';
  if (x >= 700) return '720';
  return 'sd';
}

MediaSource pickVersion(List<MediaSource> sources, Settings s, MemoryStore mem, String serverId, String groupId, {String? preferId}) {
  if (preferId != null) {
    final m = sources.where((e) => e.id == preferId).firstOrNull;
    if (m != null) return m;
  }
  final sorted = sortVersions(sources, s);
  if (s.b('prio.rememberVersion')) {
    final d = mem.version(serverId, groupId);
    if (d != null) {
      final m = sorted.where((e) => versionDescriptor(e) == d).firstOrNull;
      if (m != null) return m;
    }
  }
  return sorted.first;
}

bool _langMatch(String? lang, String want) {
  if (want == 'none') return true;
  final l = (lang ?? '').toLowerCase();
  return switch (want) {
    'chi' => l.startsWith('chi') || l.startsWith('zh') || l == 'chs' || l == 'zho' || l.contains('chinese'),
    'cht' => l == 'cht' || l.contains('hant') || l.contains('tw') || l.contains('hk'),
    'eng' => l.startsWith('en'),
    'jpn' => l.startsWith('ja') || l == 'jpn',
    'kor' => l.startsWith('ko') || l == 'kor',
    _ => l == want,
  };
}

bool _chineseTitle(MediaStream s) {
  final t = '${s.title ?? ''} ${s.displayTitle ?? ''}'.toLowerCase();
  return t.contains('中') || t.contains('简') || t.contains('繁') || t.contains('chs') || t.contains('cht') || t.contains('chinese');
}

/// Audio pick: remembered → language preference → codec preference → default.
MediaStream? pickAudio(MediaSource src, Settings s, MemoryStore mem, String serverId, String groupId) {
  final a = src.audios;
  if (a.isEmpty) return null;
  if (s.b('prio.rememberAudio')) {
    final m = mem.audio(serverId, groupId);
    if (m != null) {
      final hit = a.where((x) => x.language == m['language'] && (m['title'] == null || x.title == m['title'])).firstOrNull ?? a.where((x) => x.language == m['language']).firstOrNull;
      if (hit != null) return hit;
    }
  }
  // Skip tracks the player cannot decode when a playable one exists (TrueHD remuxes
  // usually carry an AC3/EAC3 compatibility track).
  final pass = s.b('decoder.audioPassthrough');
  final playable = a.where((x) => audioPlayable(x, passthrough: pass)).toList();
  final pool = playable.isEmpty ? a : playable;
  var cand = pool.where((x) => _langMatch(x.language, s.s('prio.audioLang'))).toList();
  if (cand.isEmpty) cand = pool;
  switch (s.s('prio.audioCodec')) {
    case 'lossless':
      final l = cand.where((x) => ['truehd', 'flac', 'dts', 'pcm', 'alac'].any((c) => (x.codec ?? '').contains(c))).firstOrNull;
      if (l != null) return l;
    case 'atmos':
      final l = cand.where((x) => x.label.toLowerCase().contains('atmos') || (x.profile ?? '').toLowerCase().contains('atmos')).firstOrNull;
      if (l != null) return l;
    case 'compat':
      final l = cand.where((x) => ['aac', 'ac3', 'eac3', 'mp3'].contains(x.codec)).firstOrNull;
      if (l != null) return l;
  }
  return cand.where((x) => x.isDefault).firstOrNull ?? cand.first;
}

/// Subtitle pick: remembered → mode → language → format. Null means off.
MediaStream? pickSubtitle(MediaSource src, Settings s, MemoryStore mem, String serverId, String groupId, MediaStream? audio) {
  final subs = src.subtitles;
  if (subs.isEmpty) return null;
  final m = mem.subtitle(serverId, groupId);
  if (m != null) {
    if (m['off'] == true) return null;
    final hit = subs.where((x) => x.language == m['language'] && x.title == m['title']).firstOrNull ?? subs.where((x) => x.language == m['language']).firstOrNull;
    if (hit != null) return hit;
  }
  switch (s.s('prio.subtitleMode')) {
    case 'off':
      return null;
    case 'forced':
      return subs.where((x) => x.isForced).firstOrNull;
    case 'default':
      return subs.where((x) => x.isDefault).firstOrNull;
  }
  final want = s.s('prio.subtitleLang');
  // If the chosen audio is already in the preferred language, prefer forced subs only.
  if (audio != null && _langMatch(audio.language, want) && want != 'none') {
    return subs.where((x) => x.isForced).firstOrNull;
  }
  bool renderable(MediaStream x) => !unsupportedSubtitleCodecs.contains((x.codec ?? '').toLowerCase());
  var cand = subs.where((x) => renderable(x) && (_langMatch(x.language, want) || (want == 'chi' && _chineseTitle(x)))).toList();
  if (cand.isEmpty) return subs.where((x) => x.isDefault).firstOrNull;
  int fmt(MediaStream x) {
    final c = (x.codec ?? '').toLowerCase();
    return switch (s.s('prio.subtitleFormat')) {
      'ass' => c == 'ass' || c == 'ssa' ? 0 : 1,
      'srt' => c == 'subrip' || c == 'srt' ? 0 : 1,
      'pgs' => c.contains('pgs') || c.contains('dvd') ? 0 : 1,
      _ => 0,
    };
  }

  cand.sort((a, b) {
    final f = fmt(a).compareTo(fmt(b));
    if (f != 0) return f;
    // Prefer simplified over traditional for "chi", bilingual next.
    int t(MediaStream x) {
      final l = '${x.title} ${x.displayTitle}'.toLowerCase();
      if (l.contains('简') || l.contains('chs') || l.contains('sc')) return 0;
      if (l.contains('双语') || l.contains('中英')) return 1;
      return 2;
    }

    return t(a).compareTo(t(b));
  });
  return cand.first;
}

/// Calls PlaybackInfo and decides direct play / direct stream / transcode / strm.
Future<PlaybackPlan> resolvePlayback(
  EmbyClient c,
  MediaItem item,
  Settings s, {
  required MediaSource source,
  MediaStream? audio,
  MediaStream? subtitle,
  int startTicks = 0,
  bool? forceTranscode,
  int? bitrate,
}) async {
  final mode = s.s('player.playMode');
  final transcode = forceTranscode ?? (mode == 'transcode');
  final br = bitrate ?? s.i('player.transcodeBitrate');
  final maxH = br <= 0 ? null : (br >= 10000000 ? 1080 : (br >= 4000000 ? 720 : 480));
  final info = await c.playbackInfo(item.id, {
    'DeviceProfile': deviceProfile(maxBitrate: transcode && br > 0 ? br : 200000000, passthrough: s.b('decoder.audioPassthrough')),
    if (source.id.isNotEmpty) 'MediaSourceId': source.id,
    'StartTimeTicks': 0,
    'AudioStreamIndex': audio?.index,
    'SubtitleStreamIndex': subtitle?.index,
    'EnableDirectPlay': !transcode,
    'EnableDirectStream': !transcode,
    'EnableTranscoding': transcode || mode != 'direct',
    'MaxStreamingBitrate': transcode && br > 0 ? br : 200000000,
    if (maxH != null && transcode) 'MaxHeight': maxH,
    'AllowVideoStreamCopy': !transcode,
    'AllowAudioStreamCopy': !transcode,
    'IsPlayback': true,
    'AutoOpenLiveStream': true,
  });
  if (info.errorCode != null && info.mediaSources.isEmpty) throw EmbyException('服务器拒绝播放：${info.errorCode}');
  final src = info.mediaSources.where((m) => m.id == source.id).firstOrNull ?? info.mediaSources.firstOrNull ?? source;
  if (src.id.isEmpty && info.mediaSources.isEmpty) throw EmbyException('服务器没有返回可播放的媒体源');
  final headers = {'User-Agent': c.userAgent};

  // External subtitle URLs (text subs delivered externally by the server).
  final ext = <(String, String, String?)>[];
  for (final st in src.subtitles) {
    if (st.isExternal || st.deliveryMethod == 'External') {
      final fmt = (st.codec ?? 'srt').toLowerCase() == 'subrip' ? 'srt' : (st.codec ?? 'srt').toLowerCase();
      final url = st.deliveryUrl != null ? c.resolve(st.deliveryUrl!) : c.subtitleUrl(item.id, src.id, st.index, fmt);
      ext.add((url, st.label, st.language));
    }
  }

  // STRM: open the inner remote URL directly when allowed.
  final strm = c.server.enableStrmDirectPlay || s.b('player.strmDirect');
  if (!transcode && strm && src.isStrm && (src.path ?? '').startsWith('http')) {
    return PlaybackPlan(url: src.path!, source: src, method: 'Strm', playSessionId: info.playSessionId, headers: const {}, externalSubs: ext);
  }
  if (!transcode && (src.supportsDirectPlay || src.supportsDirectStream)) {
    final container = (src.container ?? 'mkv').split(',').first;
    final url = src.directStreamUrl != null && src.directStreamUrl!.isNotEmpty ? c.resolve(src.directStreamUrl!) : c.streamUrl(item.id, src.id, container, staticFile: src.supportsDirectPlay);
    return PlaybackPlan(url: url, source: src, method: src.supportsDirectPlay ? 'DirectPlay' : 'DirectStream', playSessionId: info.playSessionId, headers: headers, externalSubs: ext);
  }
  if ((!transcode && mode == 'direct') || !src.supportsTranscoding) throw EmbyException('当前播放方式不可用，请更换版本或播放方式');
  final url = src.transcodingUrl != null && src.transcodingUrl!.isNotEmpty
      ? c.resolve(src.transcodingUrl!)
      : c.transcodeUrl(item.id, src.id, startTicks: 0, bitrate: br > 0 ? br : null, maxHeight: maxH, audioIndex: audio?.index, subtitleIndex: subtitle?.index, playSessionId: info.playSessionId);
  return PlaybackPlan(url: url, source: src, method: 'Transcode', playSessionId: info.playSessionId, headers: headers, externalSubs: ext);
}

/// Human-readable media info block (resolution, codecs, HDR, audio, size).
List<String> mediaInfoTags(MediaSource m) {
  final v = m.video;
  final a = m.audios.where((x) => x.isDefault).firstOrNull ?? m.audios.firstOrNull;
  return [
    if (v != null) ...[
      if (v.height != null) resolutionLabelFor(v),
      if (v.codec != null) v.codec!.toUpperCase(),
      if (v.isDolbyVision) 'Dolby Vision' else if (v.isHdr) (v.videoRangeType ?? 'HDR'),
      if ((v.bitDepth ?? 8) > 8) '${v.bitDepth}bit',
    ],
    if (a != null) ...[
      if (a.codec != null) a.codec!.toUpperCase(),
      if (a.channels != null)
        switch (a.channels!) {
          1 => '单声道',
          2 => '立体声',
          6 => '5.1声道',
          8 => '7.1声道',
          _ => '${a.channels}声道',
        },
    ],
    if (m.container != null) m.container!.toUpperCase(),
    if (m.size != null) _size(m.size!),
  ];
}

String resolutionLabelFor(MediaStream v) {
  final w = v.width ?? 0, h = v.height ?? 0;
  if (w >= 3800 || h >= 2100) return '4K';
  if (w >= 2500 || h >= 1400) return '2K';
  if (w >= 1900 || h >= 1000) return '1080P';
  if (w >= 1200 || h >= 700) return '720P';
  return '${h}P';
}

String _size(int b) => b >= 1 << 30 ? '${(b / (1 << 30)).toStringAsFixed(2)} GB' : '${(b / (1 << 20)).toStringAsFixed(0)} MB';

String versionLabel(MediaSource m) {
  final tags = mediaInfoTags(m);
  final n = m.name;
  return n != null && n.isNotEmpty ? '$n  ${tags.take(4).join(' ')}' : tags.join(' ');
}
