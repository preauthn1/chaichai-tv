import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../data/emby/emby_client.dart';
import 'app_state.dart';

/// Select the client per image request so changing the server or proxy also affects artwork.
class TvImageFiles extends FileService {
  TvImageFiles(this.app) {
    concurrentFetches = 4;
  }
  final AppState app;

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) async {
    var uri = Uri.parse(url);
    for (var redirects = 0; redirects <= 5; redirects++) {
      final server = app.servers.servers.where((s) {
        final base = Uri.parse(s.endpoint.baseUrl);
        return base.origin == uri.origin && uri.path.startsWith(base.path);
      }).firstOrNull;
      final proxy = server == null ? app.proxyForHost(uri.host, media: false) : app.proxyForServer(server);
      final client = appHttpClient(trustAll: false, proxy: proxy);
      if (server?.trustAllCerts == true) {
        client.badCertificateCallback = (_, host, port) => host == server!.endpoint.host && port == server.endpoint.port;
      }
      try {
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        if (redirects == 0 && server != null) headers?.forEach(request.headers.set);
        final response = await request.close().timeout(const Duration(seconds: 30));
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (response.isRedirect && location != null) {
          client.close(force: true);
          uri = uri.resolve(location);
          continue;
        }
        client.close();
        return _ImageResponse(response);
      } catch (_) {
        client.close(force: true);
        rethrow;
      }
    }
    throw const HttpException('图片重定向过多');
  }
}

class _ImageResponse implements FileServiceResponse {
  _ImageResponse(this.response);
  final HttpClientResponse response;
  @override
  Stream<List<int>> get content => response.timeout(const Duration(seconds: 30));
  @override
  int? get contentLength => response.contentLength < 0 ? null : response.contentLength;
  @override
  int get statusCode => response.statusCode;
  @override
  DateTime get validTill => DateTime.now().add(const Duration(days: 1));
  @override
  String? get eTag => response.headers.value(HttpHeaders.etagHeader);
  @override
  String get fileExtension => switch (response.headers.contentType?.subType) {
    'png' => 'png',
    'webp' => 'webp',
    _ => 'jpg',
  };
}
