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

  static m3.FtvMedia3PlayerController? _ctl;

  Future<void> play(EmbyClient c, MediaItem item, {int startTicks = 0, String? sourceId}) async {
    final s = app.settings;
    final ctl = _ctl ??= m3.FtvMedia3PlayerController();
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
          headers: c.mediaHeaders,
          userAgent: c.userAgent,
          getDirectLink: ({required item, onProgress, required requestId}) async {
            final full = await c.item(item.id);
            final src = pickVersion(full.mediaSources, s, app.memory, sid, group, preferId: item.id == items[start].id ? sourceId : null);
            final a = pickAudio(src, s, app.memory, sid, group);
            final sub = pickSubtitle(src, s, app.memory, sid, group, a);
            final plan = await resolvePlayback(c, full, s, source: src, audio: a, subtitle: sub, startTicks: (item.startPosition ?? 0) * 10000000);
            await c
                .reportStart({
                  'ItemId': full.id,
                  'MediaSourceId': src.id,
                  'PlaySessionId': plan.playSessionId,
                  'PositionTicks': 0,
                  'PlayMethod': plan.method == 'Transcode' ? 'Transcode' : 'DirectPlay',
                })
                .catchError((_) {});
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
            await c.reportProgress({'ItemId': id, 'PositionTicks': position * 10000000, 'IsPaused': false, 'EventName': 'TimeUpdate'}).catchError((_) {});
            if (duration > 0 && position >= duration - 2) {
              await c.reportStopped({'ItemId': id, 'PositionTicks': position * 10000000}).catchError((_) {});
            }
          },
        ),
      );
    }
    await ctl.openNativePlayer(playlist: playlist, initialIndex: start);
  }
}
