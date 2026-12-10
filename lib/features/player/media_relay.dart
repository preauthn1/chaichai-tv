import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import '../../data/emby/emby_client.dart';

/// Loopback relay between mpv and the app's authenticated proxy (mihomo or a user proxy).
///
/// mpv's ffmpeg sends HTTPS through a proxy with CONNECT and only adds credentials after a
/// 407 whose `Proxy-Authenticate` carries a realm. mihomo answers `Proxy-Authenticate: Basic`
/// without one, so ffmpeg never authenticates and every stream fails with "Failed to open".
/// The relay accepts mpv's plain requests on 127.0.0.1 and forwards them upstream with the
/// credentials attached up front.
///
/// Boundary: bound to loopback, alive only while a player page is open, and protected by its
/// own random credentials that only mpv is given. It answers unauthenticated requests with a
/// 407 that carries a realm, which ffmpeg does honour. Any host is allowed, because Emby's
/// `original.*` URLs often redirect to a CDN or cloud-drive host the app cannot know up front.
class MediaProxyRelay {
  MediaProxyRelay._(this._server, this._upstream, this._user, this._pass);

  final ServerSocket _server;
  final OutboundProxy _upstream;
  final String _user, _pass;
  bool _closed = false;
  final _open = <Socket>{};

  /// Runs the relay in the current isolate. Use [spawn] from UI code.
  static Future<MediaProxyRelay> start(OutboundProxy upstream) async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final rnd = Random.secure();
    String token() => base64Url.encode(List.generate(18, (_) => rnd.nextInt(256))).replaceAll(RegExp(r'[=\-_]'), 'x');
    final r = MediaProxyRelay._(s, upstream, 'mpv${token().substring(0, 6)}', token());
    s.listen(r._serve, onError: (_) {});
    return r;
  }

  /// Runs the relay in its own isolate: every video byte passes through it, and on the UI
  /// isolate that copying competes with frame building (stutter on TV CPUs).
  static Future<RelayHandle> spawn(OutboundProxy upstream) async {
    final ready = ReceivePort();
    // errorsAreFatal: false — a socket error that escapes (e.g. a write failing after the
    // upstream reset) must never kill the relay; a dead relay refuses every later connection.
    final iso = await Isolate.spawn(_isolateMain, (ready.sendPort, upstream.host, upstream.port, upstream.username, upstream.password), debugName: 'media-relay', errorsAreFatal: false);
    final msg = await ready.first.timeout(const Duration(seconds: 10)) as (String, SendPort);
    return RelayHandle._(iso, msg.$1, msg.$2);
  }

  static Future<void> _isolateMain((SendPort, String, int, String?, String?) a) => runZonedGuarded(() => _isolateBody(a), (_, _) {}) ?? Future.value();

  static Future<void> _isolateBody((SendPort, String, int, String?, String?) a) async {
    final relay = await start(OutboundProxy(scheme: 'http', host: a.$2, port: a.$3, username: a.$4, password: a.$5));
    final control = ReceivePort();
    a.$1.send((relay.url, control.sendPort));
    await control.first;
    await relay.close();
    control.close();
  }

  /// Proxy URL for mpv, credentials inline.
  String get url => 'http://$_user:$_pass@127.0.0.1:${_server.port}';
  int get port => _server.port;

  bool _authorized(List<String> lines) {
    final want = base64.encode(utf8.encode('$_user:$_pass'));
    for (final l in lines.skip(1)) {
      final i = l.indexOf(':');
      if (i <= 0 || l.substring(0, i).trim().toLowerCase() != 'proxy-authorization') continue;
      final auth = l.substring(i + 1).trim().split(RegExp(r' +'));
      if (auth.length == 2 && auth.first.toLowerCase() == 'basic' && auth.last == want) return true;
    }
    return false;
  }

  Future<void> close() async {
    _closed = true;
    await _server.close();
    for (final c in _open.toList()) {
      c.destroy();
    }
    _open.clear();
  }

  String get _auth => _upstream.username == null ? '' : 'Proxy-Authorization: Basic ${base64.encode(utf8.encode('${_upstream.username}:${_upstream.password ?? ''}'))}\r\n';

  Future<void> _serve(Socket client) async {
    if (_closed) return client.destroy();
    // Write errors (peer reset/broken pipe) surface on `done`; unobserved they are unhandled.
    client.done.catchError((_) {});
    _open.add(client);
    final cin = StreamIterator<Uint8List>(client);
    Socket? up;
    StreamIterator<Uint8List>? uin;
    try {
      final (head, rest) = await _readHead(cin).timeout(const Duration(seconds: 15));
      if (head == null) return _drop(client);
      final lines = latin1.decode(head).split('\r\n');
      final parts = lines.first.split(' ');
      if (parts.length < 3) return await _reply(client, 400);
      final method = parts[0].toUpperCase();
      final target = parts[1];
      if (method != 'CONNECT') {
        final u = Uri.tryParse(target);
        if (u == null || !u.hasScheme || u.host.isEmpty) return await _reply(client, 400);
      }
      if (!_authorized(lines)) return await _reply(client, 407);

      up = await Socket.connect(_upstream.host, _upstream.port, timeout: const Duration(seconds: 10));
      up.done.catchError((_) {});
      if (_closed) return _drop(client, up);
      _open.add(up);
      uin = StreamIterator<Uint8List>(up);
      if (method == 'CONNECT') {
        up.add(latin1.encode('CONNECT $target HTTP/1.1\r\nHost: $target\r\n$_auth\r\n'));
        await up.flush();
        final (resp, upRest) = await _readHead(uin).timeout(const Duration(seconds: 20));
        if (resp == null) return _drop(client, up);
        client.add(resp);
        final status = int.tryParse(latin1.decode(resp).split(' ').elementAtOrNull(1) ?? '') ?? 0;
        if (status != 200) {
          await client.flush();
          return _drop(client, up);
        }
        if (rest.isNotEmpty) up.add(rest);
        if (upRest.isNotEmpty) client.add(upRest);
      } else {
        // Plain http:// request: swap the relay credentials for the upstream ones.
        final kept = [
          for (final l in lines)
            if (l.isNotEmpty && !RegExp(r'^(?:proxy-authorization|proxy-connection|connection):', caseSensitive: false).hasMatch(l)) l,
        ];
        up.add(latin1.encode('${kept.join('\r\n')}\r\nConnection: close\r\n$_auth\r\n'));
        if (rest.isNotEmpty) up.add(rest);
      }
      await Future.wait([_copy(cin, up), _copy(uin, client)]);
    } catch (_) {
      // fall through to cleanup
    }
    _drop(client, up);
  }

  /// Copies until one side ends; then closes the writer so the other copy ends too.
  /// Flushes only every ~1 MiB: awaiting a flush per chunk made each 64 KiB read a round
  /// trip through the event loop and capped throughput on TV CPUs.
  Future<void> _copy(StreamIterator<Uint8List> from, Socket to) async {
    try {
      var pending = 0;
      while (await from.moveNext()) {
        final chunk = from.current;
        to.add(chunk);
        pending += chunk.length;
        if (pending >= 1 << 20) {
          pending = 0;
          await to.flush();
        }
      }
    } catch (_) {}
    try {
      await to.flush();
    } catch (_) {}
    to.destroy();
  }

  void _drop(Socket a, [Socket? b]) {
    a.destroy();
    b?.destroy();
    _open
      ..remove(a)
      ..remove(b);
  }

  /// Reads until the blank line that ends an HTTP head; returns the head and any extra bytes.
  static Future<(Uint8List?, Uint8List)> _readHead(StreamIterator<Uint8List> it) async {
    final buf = BytesBuilder(copy: false);
    while (buf.length <= 16 * 1024 && await it.moveNext()) {
      buf.add(it.current);
      final b = buf.toBytes();
      for (var i = 3; i < b.length; i++) {
        if (b[i - 3] == 13 && b[i - 2] == 10 && b[i - 1] == 13 && b[i] == 10) {
          return (Uint8List.fromList(b.sublist(0, i + 1)), Uint8List.fromList(b.sublist(i + 1)));
        }
      }
    }
    return (null, Uint8List(0));
  }

  Future<void> _reply(Socket c, int code) async {
    final text = switch (code) {
      407 => 'Proxy Authentication Required',
      403 => 'Forbidden',
      _ => 'Bad Request',
    };
    final challenge = code == 407 ? 'Proxy-Authenticate: Basic realm="chaichai"\r\n' : '';
    c.add(latin1.encode('HTTP/1.1 $code $text\r\n${challenge}Content-Length: 0\r\nConnection: close\r\n\r\n'));
    await c.flush();
    _drop(c);
  }
}

/// Handle to a relay running in a background isolate.
class RelayHandle {
  RelayHandle._(this._isolate, this.url, this._control);
  final Isolate _isolate;
  final SendPort _control;
  final String url;
  bool _closed = false;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _control.send(null);
    // Give it a moment to close sockets, then make sure it is gone.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _isolate.kill(priority: Isolate.immediate);
  }
}
