import 'package:cached_network_image/cached_network_image.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:media_kit/media_kit.dart';

import 'app/app_state.dart';
import 'app/image_cache.dart';
import 'app/router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  final app = await AppState.create();
  CachedNetworkImageProvider.defaultCacheManager = CacheManager(Config('tv-artwork', fileService: TvImageFiles(app), maxNrOfCacheObjects: 220));
  // TV grids need covers warm, but 1–2 GB boxes suffer GC storms from Flutter's default 1000
  // image entries. Limit both decoded bytes and entry bookkeeping.
  PaintingBinding.instance.imageCache
    ..maximumSize = 160
    ..maximumSizeBytes = 64 << 20;
  runApp(ChaiChaiApp(app: app));
}
