import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'app/app_state.dart';
import 'app/router.dart';
import 'app/image_cache.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'app/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  final app = await AppState.create();
  CachedNetworkImageProvider.defaultCacheManager = CacheManager(Config('tv-artwork', fileService: TvImageFiles(app), maxNrOfCacheObjects: 300));
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 << 20;
  final svc = Services(app);
  runApp(ChaiChaiApp(app: app, svc: svc));
  unawaited(svc.start());
}
