import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:chaichai_tv/data/emby/emby_client.dart';
import 'package:chaichai_tv/features/player/media_relay.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake upstream proxy that, like mihomo, answers 407 unless Proxy-Authorization is present.
Future<(ServerSocket, List<String>)> fakeProxy(String user, String pass) async {
  final seen = <String>[];
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final want = 'Proxy-Authorization: Basic ${base64.encode(utf8.encode('$user:$pass'))}';
  s.listen((c) {
    final buf = StringBuffer();
    c.listen((d) {
      buf.write(latin1.decode(d));
      final t = buf.toString();
      if (!t.contains('\r\n\r\n')) return;
      seen.add(t.split('\r\n').first);
      if (!t.contains(want)) {
        c.write('HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic\r\nContent-Length: 0\r\n\r\n');
        c.close();
        return;
      }
      if (t.startsWith('CONNECT')) {
        c.write('HTTP/1.1 200 Connection established\r\n\r\n');
        c.close();
      } else {
        c.write('HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok');
        c.close();
      }
    }, onError: (_) {});
  });
  return (s, seen);
}

Future<String> send(int port, String req) async {
  final c = await Socket.connect(InternetAddress.loopbackIPv4, port);
  c.write(req);
  final out = StringBuffer();
  await for (final d in c.timeout(const Duration(seconds: 3), onTimeout: (s) => s.close())) {
    out.write(latin1.decode(d));
    if (out.toString().contains('\r\n\r\n') && req.startsWith('CONNECT')) break;
  }
  c.destroy();
  return out.toString();
}

void main() {
  test('relay authenticates the player and supplies credentials to the upstream', () async {
    final random = Random.secure();
    final user = random.nextInt(1 << 30).toString();
    final pass = random.nextInt(1 << 30).toString();
    final (up, seen) = await fakeProxy(user, pass);
    final relay = await MediaProxyRelay.start(OutboundProxy(scheme: 'http', host: '127.0.0.1', port: up.port, username: user, password: pass));
    final port = relay.port;
    final cred = Uri.parse(relay.url).userInfo;
    final auth = 'Proxy-Authorization: Basic ${base64.encode(utf8.encode(Uri.decodeComponent(cred)))}\r\n';

    // Without the relay's own credentials: 407 with a realm (ffmpeg needs the realm to retry).
    final denied = await send(port, 'CONNECT other.example.org:443 HTTP/1.1\r\nHost: other.example.org:443\r\n\r\n');
    expect(denied, startsWith('HTTP/1.1 407'));
    expect(denied, contains('realm='));
    expect(seen, isEmpty);
    // With them: forwarded to the upstream with the upstream's credentials, any host (CDN redirects).
    final ok = await send(port, 'CONNECT cdn.example.net:443 HTTP/1.1\r\nHost: cdn.example.net:443\r\n$auth\r\n');
    expect(ok, startsWith('HTTP/1.1 200'));
    final plain = await send(port, 'GET http://emby.example.com/x HTTP/1.1\r\nHost: emby.example.com\r\n$auth\r\n');
    expect(plain, contains('200 OK'));

    await relay.close();
    await up.close();
  });
}
