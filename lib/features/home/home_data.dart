import 'dart:async';

import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import '../../data/store/settings.dart';

/// Everything the home "媒体" tab shows; also serialisable as a startup snapshot.
class HomeData {
  HomeData({required this.resume, required this.views, required this.favorites, required this.latest});
  final List<MediaItem> resume, views, favorites;
  final Map<String, List<MediaItem>> latest;

  HomeData withoutViews(Set<String> hidden) => hidden.isEmpty
      ? this
      : HomeData(
          resume: resume,
          views: views.where((v) => !hidden.contains(v.id)).toList(),
          favorites: favorites,
          latest: {
            for (final e in latest.entries)
              if (!hidden.contains(e.key)) e.key: e.value,
          },
        );

  bool get isEmpty => resume.isEmpty && views.isEmpty && favorites.isEmpty && latest.values.every((l) => l.isEmpty);
  MediaItem? get hero => resume.firstOrNull ?? latest.values.expand((l) => l).firstOrNull;

  static const _skipLatest = {'livetv', 'playlists', 'music', 'books', 'photos', 'folders'};

  static Future<HomeData> load(EmbyClient c, Settings s) async {
    final limit = s.i('home.latestLimit');
    final unplayedOnly = s.b('home.unplayedOnly');
    final follow = s.b('home.followLibrarySort');
    final views = await c.views();
    final resumeF = s.b('home.resume') ? c.resume(limit: limit).catchError((_) => <MediaItem>[]) : Future.value(<MediaItem>[]);
    final favF = s.b('home.favorites') ? c.favorites(limit: limit).catchError((_) => <MediaItem>[]) : Future.value(<MediaItem>[]);
    final latest = <String, List<MediaItem>>{};
    if (s.b('home.latestPerLibrary')) {
      await Future.wait([
        for (final v in views.where((v) => !_skipLatest.contains(v.collectionType)))
          () async {
            try {
              List<MediaItem> l;
              if (follow || unplayedOnly) {
                final sortName = s.b('library.perLibrarySort') ? s.prefs.getString('lib.sort.${v.id}') : null;
                final sort = follow ? LibrarySort.byName(sortName ?? s.s('library.defaultSort')) : LibrarySort.dateAdded;
                l = (await c.items(
                  parentId: v.id,
                  sort: sort,
                  includeTypes: v.collectionType == 'tvshows' ? 'Series' : (v.collectionType == 'movies' ? 'Movie' : 'Movie,Series,Video'),
                  filters: unplayedOnly ? 'IsUnplayed' : null,
                  limit: limit,
                )).items;
              } else {
                l = await c.latest(parentId: v.id, limit: limit);
              }
              latest[v.id] = l;
            } catch (_) {
              latest[v.id] = const [];
            }
          }(),
      ]);
    }
    return HomeData(resume: await resumeF, views: views, favorites: await favF, latest: latest);
  }

  Map<String, dynamic> toSnapshot() => {
    'resume': [for (final i in resume) i.raw],
    'views': [for (final i in views) i.raw],
    'favorites': [for (final i in favorites) i.raw],
    'latest': {
      for (final e in latest.entries) e.key: [for (final i in e.value) i.raw],
    },
  };

  static HomeData? fromSnapshot(Map? m) {
    if (m == null) return null;
    List<MediaItem> l(Object? v) => v is List ? v.whereType<Map>().map((e) => MediaItem(e.cast())).toList() : const [];
    try {
      return HomeData(resume: l(m['resume']), views: l(m['views']), favorites: l(m['favorites']), latest: {for (final e in ((m['latest'] as Map?) ?? const {}).entries) '${e.key}': l(e.value)});
    } catch (_) {
      return null;
    }
  }
}
