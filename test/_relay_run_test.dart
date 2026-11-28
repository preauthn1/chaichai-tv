import 'dart:io';
import 'package:chaichai_tv/data/emby/emby_client.dart';
import 'package:chaichai_tv/features/player/media_relay.dart';
import 'package:flutter_test/flutter_test.dart';
void main() {
  test('live', () async {
    final r = await MediaProxyRelay.start(const OutboundProxy(scheme: 'http', host: '127.0.0.1', port: 17891, username: 'cc', password: 'pw'));
    final f = File('/tmp/scratch/relayrun/url')..writeAsStringSync(r.url);
    for (var i = 0; i < 40 && f.existsSync(); i++) { await Future<void>.delayed(const Duration(seconds: 1)); }
    await r.close();
  }, timeout: const Timeout(Duration(seconds: 60)));
}
