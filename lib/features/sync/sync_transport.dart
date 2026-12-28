import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef SyncEventHandler = Future<List<String>> Function(
  String sourceDeviceId,
  List<Map<String, Object?>> events,
);

bool _isLocalNetworkAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    final a = bytes[0], b = bytes[1];
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254) ||
        a == 127;
  }
  if (address.type == InternetAddressType.IPv6) {
    if (bytes.every((value) => value == 0)) return false;
    final loopback = bytes.take(15).every((value) => value == 0) && bytes[15] == 1;
    return loopback || (bytes[0] & 0xfe) == 0xfc ||
        (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80);
  }
  return false;
}

class SyncTransportServer {
  SyncTransportServer._(this._server, this.branchId, this.deviceId, this.token);
  final HttpServer _server;
  final String branchId;
  final String deviceId;
  final String token;
  bool _closed = false;

  int get port => _server.port;
  String get address => _server.address.address;

  static Future<SyncTransportServer> start({
    required String branchId,
    required String deviceId,
    required String token,
    required SyncEventHandler onEvents,
    InternetAddress? bindAddress,
    int port = 8788,
  }) async {
    if (branchId.trim().isEmpty || deviceId.trim().isEmpty || token.length < 24) {
      throw ArgumentError('Branch, device aur kam az kam 24-character pairing token zaroori hai.');
    }
    final server = await HttpServer.bind(bindAddress ?? InternetAddress.anyIPv4, port);
    final transport = SyncTransportServer._(server, branchId, deviceId, token);
    server.listen((request) async {
      try {
        final remote = request.connectionInfo?.remoteAddress;
        if (remote == null || !_isLocalNetworkAddress(remote)) {
          request.response.statusCode = HttpStatus.forbidden;
          await request.response.close();
          return;
        }
        if (request.method == 'GET' && request.uri.path == '/health') {
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'ok': true, 'protocol': 1, 'branchId': branchId, 'deviceId': deviceId,
          }));
          await request.response.close();
          return;
        }
        if (request.method != 'POST' || request.uri.path != '/sync/push') {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        if (request.headers.value(HttpHeaders.authorizationHeader) != 'Bearer $token') {
          request.response.statusCode = HttpStatus.unauthorized;
          await request.response.close();
          return;
        }
        final bodyBytes = BytesBuilder(copy: false);
        var receivedBytes = 0;
        await for (final chunk in request) {
          receivedBytes += chunk.length;
          if (receivedBytes > 1024 * 1024) {
            request.response.statusCode = HttpStatus.requestEntityTooLarge;
            await request.response.close();
            return;
          }
          bodyBytes.add(chunk);
        }
        final decoded = jsonDecode(utf8.decode(bodyBytes.takeBytes()));
        if (decoded is! Map<String, dynamic> ||
            decoded['protocol'] != 1 ||
            decoded['branchId'] != branchId ||
            decoded['sourceDeviceId'] is! String ||
            decoded['events'] is! List) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        final source = decoded['sourceDeviceId'] as String;
        final rawEvents = decoded['events'] as List;
        if (source.trim().isEmpty || source.length > 128 || rawEvents.length > 100) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        if (source == deviceId) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        final events = <Map<String, Object?>>[];
        final eventIds = <String>{};
        for (final value in rawEvents) {
          if (value is! Map) {
            request.response.statusCode = HttpStatus.badRequest;
            await request.response.close();
            return;
          }
          final event = Map<String, Object?>.from(value);
          final eventId = event['eventUuid'];
          final aggregateType = event['aggregateType'];
          final aggregateId = event['aggregateId'];
          final payloadJson = event['payloadJson'];
          final createdAt = event['createdAt'];
          if (eventId is! String || eventId.trim().isEmpty ||
              aggregateType is! String || aggregateType.trim().isEmpty ||
              aggregateId is! String || aggregateId.trim().isEmpty ||
              payloadJson is! String || payloadJson.length > 128 * 1024 ||
              createdAt is! String || DateTime.tryParse(createdAt) == null ||
              !eventIds.add(eventId)) {
            request.response.statusCode = HttpStatus.badRequest;
            await request.response.close();
            return;
          }
          final payload = jsonDecode(payloadJson);
          if (payload is! Map<String, dynamic>) {
            request.response.statusCode = HttpStatus.badRequest;
            await request.response.close();
            return;
          }
          events.add(event);
        }
        final accepted = await onEvents(source, events);
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'accepted': accepted}));
        await request.response.close();
      } catch (_) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
      }
    });
    return transport;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _server.close(force: true);
  }
}

class SyncTransportClient {
  const SyncTransportClient();

  Future<List<String>> push({
    required Uri serverUri,
    required String token,
    required String branchId,
    required String deviceId,
    required List<Map<String, Object?>> events,
  }) async {
    if (serverUri.scheme != 'http' || serverUri.host.isEmpty || token.length < 24) {
      throw ArgumentError('Valid local HTTP address aur pairing token zaroori hain.');
    }
    if (events.length > 100) throw ArgumentError('Ek batch mein maximum 100 events bheje ja sakte hain.');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(serverUri.resolve('/sync/push'));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..contentType = ContentType.json;
      request.write(jsonEncode({
        'protocol': 1,
        'branchId': branchId,
        'sourceDeviceId': deviceId,
        'events': events,
      }));
      final response = await request.close().timeout(const Duration(seconds: 15));
      final responseText = await utf8.decoder.bind(response).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Sync server ne HTTP ${response.statusCode} return kiya.');
      }
      final decoded = jsonDecode(responseText);
      if (decoded is! Map || decoded['accepted'] is! List) {
        throw const FormatException('Sync server ka response valid nahi.');
      }
      return (decoded['accepted'] as List).whereType<String>().toList();
    } finally {
      client.close(force: true);
    }
  }
}
