import 'dart:async';

import '../../app/app_state.dart';
import '../../data/danmaku/danmaku_api.dart';
import '../../data/emby/models.dart';

/// Loads danmaku for an item: remembered match → series anime id + episode index →
/// /match on each enabled source (in order) → optional aggressive title search.
class DanmakuLoader {
  DanmakuLoader(this.app);
  final AppState app;

  Future<(DanmakuMatch, List<DanmakuComment>)?> load(String serverId, MediaItem item, {MediaSource? source, bool forceRematch = false}) async {
    final s = app.settings;
    final sources = app.danmakuSources.where((x) => x.enabled && x.base.isNotEmpty).toList();
    if (sources.isEmpty) return null;
    final ch = s.i('dm.chConvert');

    Future<List<DanmakuComment>?> fetch(DanmakuMatch m) async {
      final src = sources.where((x) => x.name == m.source).firstOrNull ?? sources.first;
      final api = app.danmakuApi(src);
      try {
        return await api.comments(m.episodeId, chConvert: ch).timeout(const Duration(seconds: 20));
      } catch (_) {
        return null;
      } finally {
        api.close();
      }
    }

    if (!forceRematch) {
      final mem = app.memory.danmaku(serverId, item.id);
      if (mem != null) {
        final m = DanmakuMatch.fromJson(mem);
        final c = await fetch(m);
        if (c != null) return (m, c);
      }
      // Series memory: same anime, pick episode by index.
      if (item.isEpisode && item.seriesId != null && item.indexNumber != null) {
        final sm = app.memory.danmakuSeries(serverId, item.seriesId!);
        if (sm != null && sm['animeId'] != null && sm['season'] == (item.parentIndexNumber ?? 1)) {
          final src = sources.where((x) => x.name == sm['source']).firstOrNull ?? sources.first;
          final api = app.danmakuApi(src);
          try {
            final b = await api.bangumi((sm['animeId'] as num).toInt()).timeout(const Duration(seconds: 15));
            final idx = item.indexNumber! - 1 + ((sm['episodeOffset'] as num?)?.toInt() ?? 0);
            if (b != null && idx >= 0 && idx < b.episodes.length) {
              final e = b.episodes[idx];
              final m = DanmakuMatch(episodeId: e.$1, animeId: b.animeId, animeTitle: b.title, episodeTitle: e.$2, type: b.type, source: src.name);
              final c = await api.comments(m.episodeId, chConvert: ch);
              await app.memory.setDanmaku(serverId, item.id, m.toJson());
              return (m, c);
            }
          } catch (_) {
          } finally {
            api.close();
          }
        }
      }
    }

    if (!s.b('dm.autoMatch') && !forceRematch) return null;
    final fileName = danmakuFileName(path: source?.path, name: item.name, seriesName: item.seriesName, season: item.parentIndexNumber, episode: item.indexNumber);
    final dur = item.runtime.inSeconds;
    for (final src in sources) {
      final api = app.danmakuApi(src);
      try {
        var matches = await api.match(fileName: fileName, fileSize: source?.size ?? 0, durationSec: dur).timeout(const Duration(seconds: 15));
        if (matches.isEmpty && s.b('dm.aggressive') && item.isEpisode && item.seriesName != null) {
          final animes = await api.searchEpisodes(item.seriesName!, episode: '${item.indexNumber ?? ''}').timeout(const Duration(seconds: 15));
          if (animes.isNotEmpty && animes.first.episodes.isNotEmpty) {
            final a = animes.first;
            final e = a.episodes.first;
            matches = [DanmakuMatch(episodeId: e.$1, animeId: a.animeId, animeTitle: a.title, episodeTitle: e.$2, type: a.type, source: src.name)];
          }
        }
        if (matches.isEmpty) continue;
        final m = matches.first;
        final c = await api.comments(m.episodeId, chConvert: ch).timeout(const Duration(seconds: 20));
        await remember(serverId, item, m);
        return (m, c);
      } catch (_) {
        continue;
      } finally {
        api.close();
      }
    }
    return null;
  }

  Future<void> remember(String serverId, MediaItem item, DanmakuMatch m) async {
    await app.memory.setDanmaku(serverId, item.id, m.toJson());
    if (item.isEpisode && item.seriesId != null && item.indexNumber != null) {
      // Remember the series → anime mapping. The offset handles anime whose episode list
      // does not start at this season's episode 1.
      final api = app.danmakuApi(app.danmakuSources.where((x) => x.name == m.source).firstOrNull ?? app.danmakuSources.first);
      try {
        final b = await api.bangumi(m.animeId).timeout(const Duration(seconds: 10));
        final pos = b?.episodes.indexWhere((e) => e.$1 == m.episodeId) ?? -1;
        await app.memory.setDanmakuSeries(serverId, item.seriesId!, {
          'animeId': m.animeId,
          'source': m.source,
          'season': item.parentIndexNumber ?? 1,
          'episodeOffset': pos >= 0 ? pos - (item.indexNumber! - 1) : 0,
        });
      } catch (_) {
      } finally {
        api.close();
      }
    }
  }
}
