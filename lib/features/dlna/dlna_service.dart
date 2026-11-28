import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../../app/app_state.dart';
import '../../app/services.dart' show systemChannel;
import '../phone_config/console_server.dart';

class DlnaPlayRequest {
  DlnaPlayRequest(this.url, this.title);
  final String url, title;
}

/// Minimal UPnP MediaRenderer (DLNA receiver): SSDP announce/answer on the LAN and
/// an AVTransport/RenderingControl control endpoint. SetAVTransportURI + Play opens
/// the URL in the player. Off unless enabled in settings.
class DlnaService {
  DlnaService(this.app);
  final AppState app;
  void Function(DlnaPlayRequest)? onPlay;
  Future<void> Function(String action, int? value)? control;
  Duration position = Duration.zero, duration = Duration.zero;
  int volume = 100;
  void playbackState(bool playing) => _state = playing ? 'PLAYING' : 'PAUSED_PLAYBACK';
  void disconnected() {
    control = null;
    position = duration = Duration.zero;
    _state = 'STOPPED';
  }

  String _time(Duration d) => [d.inHours, d.inMinutes % 60, d.inSeconds % 60].map((n) => n.toString().padLeft(2, '0')).join(':');

  HttpServer? _http;
  RawDatagramSocket? _ssdp;
  Timer? _notify;
  String? _ip;
  late final String _uuid = _loadUuid();
  String? _pendingUrl, _pendingTitle;
  String _state = 'STOPPED';

  bool get running => _http != null;
  static final _group = InternetAddress('239.255.255.250');
  static const _ssdpPort = 1900;

  String _loadUuid() {
    var u = app.settings.prefs.getString('dlna.uuid');
    if (u == null || !Uuid.isValidUUID(fromString: u.replaceFirst('uuid:', ''))) {
      u = 'uuid:${const Uuid().v4()}';
      unawaited(app.settings.prefs.setString('dlna.uuid', u));
    }
    return u;
  }

  String get _name => app.settings.s('dlna.name').trim().isEmpty ? '柴柴TV' : app.settings.s('dlna.name').trim();
  String get _location => 'http://$_ip:${_http!.port}/desc.xml';

  Future<void> _pending = Future.value();
  Future<void> _queue(Future<void> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.catchError((_) {});
    return result;
  }

  Future<void> start() => _queue(_start);
  Future<void> stop() => _queue(_stop);

  Future<void> _start() async {
    if (running) return;
    _ip = await ConsoleServer.lanAddress();
    if (_ip == null) throw StateError('未找到局域网地址');
    _http = await shelf_io.serve(_handle, _ip!, 49152 + (_uuid.hashCode & 0x3ff), shared: false).catchError((_) => shelf_io.serve(_handle, _ip!, 0));
    try {
      await systemChannel.invokeMethod<bool>('setDlnaMulticast', true);
      _ssdp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _ssdpPort, reuseAddress: true, reusePort: false);
      _ssdp!
        ..multicastLoopback = false
        ..joinMulticast(_group)
        ..listen(_onDatagram);
      _sendNotify('ssdp:alive');
      _notify = Timer.periodic(const Duration(seconds: 60), (_) => _sendNotify('ssdp:alive'));
    } catch (_) {
      await _stop();
      rethrow;
    }
  }

  Future<void> _stop() async {
    _notify?.cancel();
    if (_ssdp != null) {
      try {
        _sendNotify('ssdp:byebye');
      } on SocketException {
        /* network already disconnected */
      }
    }
    _ssdp?.close();
    _ssdp = null;
    if (_http != null) await systemChannel.invokeMethod<bool>('setDlnaMulticast', false).catchError((_) => false);
    await _http?.close(force: true);
    _http = null;
  }

  static const _types = [
    'upnp:rootdevice',
    'urn:schemas-upnp-org:device:MediaRenderer:1',
    'urn:schemas-upnp-org:service:AVTransport:1',
    'urn:schemas-upnp-org:service:RenderingControl:1',
    'urn:schemas-upnp-org:service:ConnectionManager:1',
  ];

  void _sendNotify(String nts) {
    final s = _ssdp;
    if (s == null || _http == null) return;
    for (final t in [_uuid, ..._types]) {
      final msg =
          'NOTIFY * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nCACHE-CONTROL: max-age=1800\r\nLOCATION: $_location\r\nNT: $t\r\nNTS: $nts\r\nSERVER: Android/1 UPnP/1.0 ChaiChaiTV/1\r\nUSN: ${t == _uuid ? _uuid : '$_uuid::$t'}\r\n\r\n';
      s.send(utf8.encode(msg), _group, _ssdpPort);
    }
  }

  void _onDatagram(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final d = _ssdp?.receive();
    if (d == null || _http == null) return;
    final text = utf8.decode(d.data, allowMalformed: true);
    if (!text.startsWith('M-SEARCH')) return;
    final st = RegExp(r'^ST:\s*(.+)$', multiLine: true, caseSensitive: false).firstMatch(text)?.group(1)?.trim() ?? '';
    final matches = st == 'ssdp:all' ? [_uuid, ..._types] : [if (st == _uuid || _types.contains(st)) st];
    for (final t in matches) {
      final msg =
          'HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=1800\r\nEXT:\r\nLOCATION: $_location\r\nSERVER: Android/1 UPnP/1.0 ChaiChaiTV/1\r\nST: $t\r\nUSN: ${t == _uuid ? _uuid : '$_uuid::$t'}\r\n\r\n';
      _ssdp?.send(utf8.encode(msg), d.address, d.port);
    }
  }

  static String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  String _desc() =>
      '''<?xml version="1.0" encoding="utf-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0"><specVersion><major>1</major><minor>0</minor></specVersion>
<device><deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType><friendlyName>${_esc(_name)}</friendlyName>
<manufacturer>ChaiChai</manufacturer><modelName>柴柴TV</modelName><UDN>$_uuid</UDN>
<serviceList>
<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><serviceId>urn:upnp-org:serviceId:AVTransport</serviceId><SCPDURL>/avt.xml</SCPDURL><controlURL>/ctl/avt</controlURL><eventSubURL>/evt/avt</eventSubURL></service>
<service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId><SCPDURL>/rc.xml</SCPDURL><controlURL>/ctl/rc</controlURL><eventSubURL>/evt/rc</eventSubURL></service>
<service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType><serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId><SCPDURL>/cm.xml</SCPDURL><controlURL>/ctl/cm</controlURL><eventSubURL>/evt/cm</eventSubURL></service>
</serviceList></device></root>''';

  static String _scpd(List<(String, List<String>)> actions) =>
      '''<?xml version="1.0"?>
<scpd xmlns="urn:schemas-upnp-org:service-1-0"><specVersion><major>1</major><minor>0</minor></specVersion><actionList>
${actions.map((a) => '<action><name>${a.$1}</name><argumentList>${a.$2.map((n) => '<argument><name>$n</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_$n</relatedStateVariable></argument>').join()}</argumentList></action>').join('\n')}
</actionList><serviceStateTable>${actions.expand((a) => a.$2).toSet().map((n) => '<stateVariable sendEvents="no"><name>A_ARG_TYPE_$n</name><dataType>string</dataType></stateVariable>').join()}</serviceStateTable></scpd>''';

  Response _soap(String service, String action, [Map<String, String> out = const {}]) => Response.ok(
    '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
    '<u:${action}Response xmlns:u="urn:schemas-upnp-org:service:$service:1">${out.entries.map((e) => '<${e.key}>${_esc(e.value)}</${e.key}>').join()}</u:${action}Response></s:Body></s:Envelope>',
    headers: {'content-type': 'text/xml; charset="utf-8"'},
  );

  static String? _arg(String body, String name) {
    final m = RegExp('<$name[^>]*>([\\s\\S]*?)</$name>').firstMatch(body);
    if (m == null) return null;
    return m.group(1)!.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&amp;', '&');
  }

  Future<Response> _handle(Request r) async {
    final path = '/${r.url.path}';
    if (r.method == 'GET') {
      final xml = switch (path) {
        '/desc.xml' => _desc(),
        '/avt.xml' => _scpd([
          ('SetAVTransportURI', ['InstanceID', 'CurrentURI', 'CurrentURIMetaData']),
          ('Play', ['InstanceID', 'Speed']),
          ('Stop', ['InstanceID']),
          ('Pause', ['InstanceID']),
          ('GetTransportInfo', ['InstanceID']),
          ('GetPositionInfo', ['InstanceID']),
        ]),
        '/rc.xml' => _scpd([
          ('GetVolume', ['InstanceID', 'Channel']),
          ('SetVolume', ['InstanceID', 'Channel', 'DesiredVolume']),
        ]),
        '/cm.xml' => _scpd([('GetProtocolInfo', [])]),
        _ => null,
      };
      return xml == null ? Response.notFound('') : Response.ok(xml, headers: {'content-type': 'text/xml; charset="utf-8"'});
    }
    if (r.method == 'SUBSCRIBE' || r.method == 'UNSUBSCRIBE') {
      return Response.ok('', headers: {'SID': 'uuid:${DateTime.now().microsecondsSinceEpoch}', 'TIMEOUT': 'Second-1800'});
    }
    if (r.method != 'POST') return Response(405);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in r.read()) {
      if (bytes.length + chunk.length > 256 * 1024) return Response(413);
      bytes.add(chunk);
    }
    final body = utf8.decode(bytes.takeBytes(), allowMalformed: true);
    final action = (r.headers['soapaction'] ?? '').replaceAll('"', '').split('#').last;
    switch (action) {
      case 'SetAVTransportURI':
        final uri = _arg(body, 'CurrentURI')?.trim();
        final u = uri == null ? null : Uri.tryParse(uri);
        if (u == null || u.host.isEmpty || !(u.scheme == 'http' || u.scheme == 'https')) return Response(500, body: 'unsupported uri');
        if (_pendingUrl != uri && control != null) await control!('Stop', null);
        _pendingUrl = uri;
        final meta = _arg(body, 'CurrentURIMetaData') ?? '';
        _pendingTitle = RegExp(r'<dc:title>([\s\S]*?)</dc:title>').firstMatch(meta)?.group(1) ?? '投屏播放';
        _state = 'STOPPED';
        return _soap('AVTransport', action);
      case 'Play':
        if (control != null) {
          await control!('Play', null);
        } else if (_pendingUrl != null && _state != 'PLAYING') {
          onPlay?.call(DlnaPlayRequest(_pendingUrl!, _pendingTitle ?? '投屏播放'));
          app.toast('收到投屏：${_pendingTitle ?? ''}');
          _state = 'PLAYING';
        }
        return _soap('AVTransport', action);
      case 'Stop':
      case 'Pause':
        await control?.call(action, null);
        _state = action == 'Stop' ? 'STOPPED' : 'PAUSED_PLAYBACK';
        return _soap('AVTransport', action);
      case 'GetTransportInfo':
        return _soap('AVTransport', action, {'CurrentTransportState': _state, 'CurrentTransportStatus': 'OK', 'CurrentSpeed': '1'});
      case 'GetPositionInfo':
        return _soap('AVTransport', action, {
          'Track': '1',
          'TrackDuration': _time(duration),
          'TrackURI': _pendingUrl ?? '',
          'RelTime': _time(position),
          'AbsTime': _time(position),
          'RelCount': '0',
          'AbsCount': '0',
        });
      case 'GetVolume':
        return _soap('RenderingControl', action, {'CurrentVolume': '$volume'});
      case 'SetVolume':
        final value = int.tryParse(_arg(body, 'DesiredVolume') ?? '');
        if (value == null || value < 0 || value > 100) return Response(400);
        volume = value;
        await control?.call(action, value);
        return _soap('RenderingControl', action);
      case 'GetProtocolInfo':
        return _soap('ConnectionManager', action, {'Source': '', 'Sink': 'http-get:*:video/*:*,http-get:*:audio/*:*,http-get:*:application/vnd.apple.mpegurl:*,http-get:*:application/x-mpegURL:*'});
    }
    return Response(500, body: 'unsupported action');
  }
}
