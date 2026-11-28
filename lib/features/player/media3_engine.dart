import 'dart:async';
import 'dart:io';

import 'package:flutter_tv_media3/flutter_tv_media3.dart' as m3;

import '../../app/app_state.dart';
import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import 'playback.dart';

/// Second playback engine: AndroidX Media3 in its own native Activity
/// (flutter_tv_media3). Supports auto frame-rate; it cannot host the danmaku layer,
/// which the settings screen states explicitly.
class Media3Engine {
  Media3Engine(this.app);
  final AppState app;
  static bool get supported => Platform.isAndroid;

  final _closed = Completer<void>();
  void cancel() {
    if (!_closed.isCompleted) _closed.complete();
  }

  Future<void> play(EmbyClient c, MediaItem item, {int startTicks = 0, String? sourceId}) async {
    final s = app.settings;
    final ctl = m3.FtvMedia3PlayerController();
    ctl.setConfig(
      playerSettings: m3.PlayerSettings(
        isAfrEnabled: s.s('decoder.frameRateMatch') != 'off',
        preferredAudioLanguages: [s.s('prio.audioLang')],
        preferredTextLanguages: s.s('prio.subtitleMode') == 'off' ? const [] : [s.s('prio.subtitleLang')],
      ),
    );
    final sid = c.server.id;
    final group = item.seriesId ?? item.id;
    // Build a playlist of the current season so next/previous work inside Media3.
    var items = <MediaItem>[item];
    if (item.isEpisode && item.seriesId != null) {
      try {
        final eps = await c.episodes(item.seriesId!, seasonId: item.seasonId);
        if (eps.any((e) => e.id == item.id)) items = eps;
      } catch (_) {}
    }
    if (_closed.isCompleted) return;
    final sessions = <String, Map<String, dynamic>>{};
    final live = <String, String>{};
    Future<void> finish(String id) async {
      final body = sessions.remove(id);
      final stream = live.remove(id);
      if (body != null) await c.reportStopped(body).catchError((_) {});
      if (stream != null) await c.closeLiveStream(stream).catchError((_) {});
    }

    final start = items.indexWhere((e) => e.id == item.id).clamp(0, items.length - 1);
    final playlist = <m3.PlaylistMediaItem>[];
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      playlist.add(
        m3.PlaylistMediaItem(
          id: it.id,
          url: '',
          title: it.isEpisode ? '${it.seriesName ?? ''} ${it.episodeLabel}' : it.name,
          subTitle: it.isEpisode ? it.name : null,
          description: it.overview,
          coverImg: c.poster(it),
          startPosition: i == start ? startTicks ~/ 10000000 : (it.userData?.playbackPositionTicks ?? 0) ~/ 10000000,
          headers: {'User-Agent': c.userAgent},
          userAgent: c.userAgent,
          getDirectLink: ({required item, onProgress, required requestId}) async {
            await finish(item.id);
            final full = await c.item(item.id);
            final src = full.mediaSources.isEmpty ? MediaSource({}) : pickVersion(full.mediaSources, s, app.memory, sid, group, preferId: item.id == items[start].id ? sourceId : null);
            final a = pickAudio(src, s, app.memory, sid, group);
            final sub = pickSubtitle(src, s, app.memory, sid, group, a);
            final plan = await resolvePlayback(c, full, s, source: src, audio: a, subtitle: sub, startTicks: (item.startPosition ?? 0) * 10000000);
            final body = <String, dynamic>{
              'ItemId': full.id,
              'MediaSourceId': plan.source.id,
              'PlaySessionId': plan.playSessionId,
              'PositionTicks': (item.startPosition ?? 0) * 10000000,
              'PlayMethod': plan.method == 'Strm' ? 'DirectPlay' : plan.method,
            };
            sessions[item.id] = body;
            if (plan.source.liveStreamId case final String stream) live[item.id] = stream;
            if (_closed.isCompleted) {
              await finish(item.id);
              throw StateError('播放已结束');
            }
            await c.reportStart(body).catchError((_) {});
            return m3.PlaylistMediaItem(
              id: item.id,
              url: plan.url,
              title: item.title,
              subTitle: item.subTitle,
              coverImg: item.coverImg,
              startPosition: item.startPosition,
              headers: plan.headers,
              userAgent: c.userAgent,
              subtitles: [for (final (u, t, l) in plan.externalSubs) m3.MediaItemSubtitle(url: u, language: l ?? 'und', label: t)],
              saveWatchTime: item.saveWatchTime,
            );
          },
          saveWatchTime: ({required id, required duration, required position, required playIndex}) async {
            final body = sessions[id];
            if (body == null) return;
            body['PositionTicks'] = position * 10000000;
            await c.reportProgress({...body, 'EventName': 'TimeUpdate'}).catchError((_) {});
            if (duration > 0 && position >= duration - 2) {
              await finish(id);
            }
          },
        ),
      );
    }
    final events = ctl.playerStateStream.listen((state) {
      if (state.activityDestroyed) cancel();
    });
    try {
      await ctl.openNativePlayer(playlist: playlist, initialIndex: start);
      if (ctl.playerState.lastError != null) throw EmbyException('无法启动 Media3 播放器');
      await _closed.future;
    } finally {
      await events.cancel();
      for (final id in sessions.keys.toList()) {
        await finish(id);
      }
    }
  }
}
