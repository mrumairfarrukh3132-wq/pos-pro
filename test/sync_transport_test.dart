import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/features/sync/sync_transport.dart';

void main() {
  const token = 'pos-pro-test-pairing-token-0123456789';
  const event = <String, Object?>{
    'eventUuid': 'event-1',
    'aggregateType': 'order',
    'aggregateId': 'order-1',
    'payloadJson': '{"status":"open"}',
    'createdAt': '2026-12-26T00:00:00Z',
  };

  test('local sync transport accepts authenticated same-branch batch', () async {
    List<Map<String, Object?>> received = [];
    final server = await SyncTransportServer.start(
      branchId: 'branch-a',
      deviceId: 'server-device',
      token: token,
      port: 0,
      onEvents: (source, events) async {
        expect(source, 'client-device');
        received = events;
        return events.map((e) => e['eventUuid']! as String).toList();
      },
    );
    try {
      final accepted = await const SyncTransportClient().push(
        serverUri: Uri.parse('http://127.0.0.1:${server.port}'),
        token: token,
        branchId: 'branch-a',
        deviceId: 'client-device',
        events: [event],
      );
      expect(accepted, ['event-1']);
      expect(received, [event]);
    } finally {
      await server.close();
    }
  });

  test('local sync transport rejects invalid pairing token', () async {
    final server = await SyncTransportServer.start(
      branchId: 'branch-a',
      deviceId: 'server-device',
      token: token,
      port: 0,
      onEvents: (_, events) async => events.map((e) => e['eventUuid']! as String).toList(),
    );
    try {
      await expectLater(
        const SyncTransportClient().push(
          serverUri: Uri.parse('http://127.0.0.1:${server.port}'),
          token: 'incorrect-pairing-token-0123456789',
          branchId: 'branch-a',
          deviceId: 'client-device',
          events: [event],
        ),
        throwsA(isA<HttpException>()),
      );
    } finally {
      await server.close();
    }
  });

  test('server rejects a branch mismatch', () async {
    final server = await SyncTransportServer.start(
      branchId: 'branch-a',
      deviceId: 'server-device',
      token: token,
      port: 0,
      onEvents: (_, events) async => events.map((e) => e['eventUuid']! as String).toList(),
    );
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/sync/push'));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..contentType = ContentType.json;
      request.write(jsonEncode({
        'protocol': 1, 'branchId': 'other-branch', 'sourceDeviceId': 'client',
        'events': [event],
      }));
      final response = await request.close();
      expect(response.statusCode, HttpStatus.badRequest);
      await response.drain<void>();
    } finally {
      client.close(force: true);
      await server.close();
    }
  });
  test('server rejects duplicate event IDs in one batch', () async {
    final server = await SyncTransportServer.start(
      branchId: 'branch-a',
      deviceId: 'server-device',
      token: token,
      port: 0,
      onEvents: (_, events) async => events.map((e) => e['eventUuid']! as String).toList(),
    );
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/sync/push'));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..contentType = ContentType.json;
      request.write(jsonEncode({
        'protocol': 1,
        'branchId': 'branch-a',
        'sourceDeviceId': 'client-device',
        'events': [event, event],
      }));
      final response = await request.close();
      expect(response.statusCode, HttpStatus.badRequest);
      await response.drain<void>();
    } finally {
      client.close(force: true);
      await server.close();
    }
  });

  test('server rejects non-object event payloads', () async {
    final server = await SyncTransportServer.start(
      branchId: 'branch-a',
      deviceId: 'server-device',
      token: token,
      port: 0,
      onEvents: (_, events) async => events.map((e) => e['eventUuid']! as String).toList(),
    );
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/sync/push'));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..contentType = ContentType.json;
      request.write(jsonEncode({
        'protocol': 1,
        'branchId': 'branch-a',
        'sourceDeviceId': 'client-device',
        'events': [{...event, 'payloadJson': '["not","an","object"]'}],
      }));
      final response = await request.close();
      expect(response.statusCode, HttpStatus.badRequest);
      await response.drain<void>();
    } finally {
      client.close(force: true);
      await server.close();
    }
  });

}
