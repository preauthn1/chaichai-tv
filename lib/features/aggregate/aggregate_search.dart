import 'dart:async';

import '../../app/app_state.dart';
import '../../data/emby/emby_client.dart';
import '../../data/emby/models.dart';
import '../../data/emby/server_config.dart';
import '../player/playback.dart';

class AggregateHit {
  AggregateHit(this.server, this.item);
  final ServerConfig server;
  final MediaItem item;

  List<String> get tags {
    final src = item.mediaSources.firstOrNull;
    return src == null ? [if (item.productionYear != null) '${item.productionYear}'] : mediaInfoTags(src).take(4).toList();
  }

  int get height => item.mediaSources.firstOrNull?.video?.height ?? 0;
  int get bitrate => item.mediaSources.firstOrNull?.bitrate ?? 0;
}

/// Cross-server search ("聚合搜索"/"聚合视界"): queries every logged-in server in
/// parallel with a per-server timeout and merges results.
class AggregateSearch {
  AggregateSearch(this.app);
  final AppState app;

  Iterable<ServerConfig> get _servers => app.servers.servers.where((s) => s.isLoggedIn);

  Future<List<AggregateHit>> search(String q, {void Function(ServerConfig, Object)? onError}) async {
    final out = <AggregateHit>[];
    await Future.wait(
      _servers.map((s) async {
        final c = app.clientFor(s);
        try {
          final r = await c.items(searchTerm: q, includeTypes: 'Movie,Series', limit: 30, sort: LibrarySort.nameAsc).timeout(const Duration(seconds: 12));
          // Fetch media sources for movies so versions can show resolution tags.
          final ids = r.items.where((i) => i.isMovie).map((i) => i.id).take(30).join(',');
          Map<String, MediaItem> full = {};
          if (ids.isNotEmpty) {
            try {
              final d = await c.items(ids: ids, limit: 30).timeout(const Duration(seconds: 8));
              final withSrc = await Future.wait(d.items.map((i) => c.item(i.id).timeout(const Duration(seconds: 8)).catchError((_) => i)));
              full = {for (final i in withSrc) i.id: i};
            } catch (_) {}
          }
          for (final i in r.items) {
            out.add(AggregateHit(s, full[i.id] ?? i));
          }
        } catch (e) {
          onError?.call(s, e);
        } finally {
          c.close();
        }
      }),
    );
    return out;
  }

  /// Same title on other servers: provider id match first, then name+year.
  Future<List<AggregateHit>> sameTitle(MediaItem item, {required String excludeServerId}) async {
    final out = <AggregateHit>[];
    final prov = ['Tmdb', 'Imdb', 'Tvdb'].map((k) => (k, item.providerIds[k])).where((e) => e.$2 != null && e.$2!.isNotEmpty).toList();
    await Future.wait(
      _servers.where((s) => s.id != excludeServerId).map((s) async {
        final c = app.clientFor(s);
        try {
          List<MediaItem> found = [];
          for (final (k, v) in prov) {
            found = await c.findByProviderId(k.toLowerCase(), v!).timeout(const Duration(seconds: 10));
            if (found.isNotEmpty) break;
          }
          if (found.isEmpty) {
            final r = await c.items(searchTerm: item.name, includeTypes: item.isSeries ? 'Series' : 'Movie', limit: 10).timeout(const Duration(seconds: 10));
            found = r.items.where((x) => x.name == item.name && (item.productionYear == null || x.productionYear == null || (x.productionYear! - item.productionYear!).abs() <= 1)).toList();
          }
          for (final f in found.take(3)) {
            MediaItem full = f;
            if (f.isMovie) full = await c.item(f.id).timeout(const Duration(seconds: 8)).catchError((_) => f);
            out.add(AggregateHit(s, full));
          }
        } catch (_) {
        } finally {
          c.close();
        }
      }),
    );
    return out;
  }

  static List<AggregateHit> sort(List<AggregateHit> hits, String mode, List<String> serverOrder) {
    final l = List.of(hits);
    switch (mode) {
      case 'name':
        l.sort((a, b) => a.item.name.compareTo(b.item.name));
      case 'year':
        l.sort((a, b) => (b.item.productionYear ?? 0).compareTo(a.item.productionYear ?? 0));
      case 'rating':
        l.sort((a, b) => (b.item.communityRating ?? 0).compareTo(a.item.communityRating ?? 0));
      case 'quality':
        l.sort((a, b) {
          final h = b.height.compareTo(a.height);
          return h != 0 ? h : b.bitrate.compareTo(a.bitrate);
        });
      default:
        l.sort((a, b) => serverOrder.indexOf(a.server.id).compareTo(serverOrder.indexOf(b.server.id)));
    }
    return l;
  }
}

/// Groups hits by normalised title so one card represents one work across servers.
Map<String, List<AggregateHit>> groupByWork(List<AggregateHit> hits) {
  final m = <String, List<AggregateHit>>{};
  for (final h in hits) {
    final k = '${h.item.name.trim().toLowerCase()}|${h.item.productionYear ?? ''}|${h.item.type}';
    (m[k] ??= []).add(h);
  }
  return m;
}

/// Keeps a debounce for live search input.
class SearchDebounce {
  Timer? _t;
  void run(Duration d, void Function() f) {
    _t?.cancel();
    _t = Timer(d, f);
  }

  void dispose() => _t?.cancel();
}

extension on EmbyClient {}
