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
      final pending = views.where((v) => !_skipLatest.contains(v.collectionType)).iterator;
      Future<void> loadLibraries() async {
        while (pending.moveNext()) {
          final v = pending.current;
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
        }
      }

      await Future.wait(List.generate(3, (_) => loadLibraries()));
    }
    return HomeData(resume: await resumeF, views: views, favorites: await favF, latest: latest);
  }

  static Map<String, dynamic> _card(MediaItem i) => {
    for (final k in [
      'Id',
      'Name',
      'Type',
      'CollectionType',
      'ProductionYear',
      'RunTimeTicks',
      'SeriesId',
      'SeriesName',
      'SeasonId',
      'IndexNumber',
      'ParentIndexNumber',
      'ChildCount',
      'IsFolder',
      'PrimaryImageAspectRatio',
      'ImageTags',
      'BackdropImageTags',
      'ParentBackdropItemId',
      'ParentBackdropImageTags',
      'ParentThumbItemId',
      'ParentThumbImageTag',
      'SeriesPrimaryImageTag',
      'UserData',
    ])
      if (i.raw.containsKey(k)) k: i.raw[k],
  };

  Map<String, dynamic> toSnapshot({required String userId}) => {
    'userId': userId,
    'resume': [for (final i in resume) _card(i)],
    'views': [for (final i in views) _card(i)],
    'favorites': [for (final i in favorites) _card(i)],
    'latest': {
      for (final e in latest.entries) e.key: [for (final i in e.value) _card(i)],
    },
  };

  static HomeData? fromSnapshot(Map? m, {required String userId}) {
    if (m == null || m['userId'] != userId) return null;
    List<MediaItem> l(Object? v) => v is List ? v.whereType<Map>().map((e) => MediaItem(e.cast())).toList() : const [];
    try {
      return HomeData(resume: l(m['resume']), views: l(m['views']), favorites: l(m['favorites']), latest: {for (final e in ((m['latest'] as Map?) ?? const {}).entries) '${e.key}': l(e.value)});
    } catch (_) {
      return null;
    }
  }
}
