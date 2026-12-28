import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sync_repository.dart';

/// Owner-approved, branch-scoped Firestore sync. The local staff PIN login
/// remains the authority for POS sessions; Firebase identifies installations.
class FirebaseCloudSyncService {
  FirebaseCloudSyncService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  String get _uid {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Firebase device identity is not ready.');
    return uid;
  }

  DocumentReference<Map<String, dynamic>> _business(String businessId) =>
      _firestore.collection('businesses').doc(businessId);

  DocumentReference<Map<String, dynamic>> _member(String businessId) =>
      _business(businessId).collection('members').doc(_uid);

  DocumentReference<Map<String, dynamic>> _branch(String businessId, String branchId) =>
      _business(businessId).collection('branches').doc(branchId);

  Future<Map<String, dynamic>?> membership(String businessId) async {
    final doc = await _member(businessId).get();
    return doc.exists ? doc.data() : null;
  }

  Future<void> claimOwner({
    required String businessId,
    required String branchId,
    required String businessName,
    required String branchName,
  }) async {
    final business = _business(businessId);
    final member = _member(businessId);
    final branch = _branch(businessId, branchId);
    await _firestore.runTransaction((tx) async {
      final existing = await tx.get(business);
      if (existing.exists && existing.data()?['ownerUid'] != _uid) {
        throw StateError('Is business ka cloud owner pehle se set hai.');
      }
      if (!existing.exists) {
        tx.set(business, {
          'ownerUid': _uid,
          'name': businessName,
          'createdAt': FieldValue.serverTimestamp(),
          'schemaVersion': 1,
        });
      }
      tx.set(member, {
        'uid': _uid,
        'role': 'owner',
        'branchIds': FieldValue.arrayUnion([branchId]),
        'deviceName': 'Owner device',
        'approvedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      tx.set(branch, {
        'branchId': branchId,
        'name': branchName,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    });
  }

  Future<String> createPairingInvite({
    required String businessId,
    required String branchId,
  }) async {
    await _requireOwner(businessId);
    final id = List<int>.generate(32, (_) => Random.secure().nextInt(256))
        .map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    await _branch(businessId, branchId).collection('pairingInvites').doc(id).set({
      'ownerUid': _uid,
      'branchId': branchId,
      'status': 'open',
      'createdAt': FieldValue.serverTimestamp(),
      'expiresAt': Timestamp.fromDate(DateTime.now().toUtc().add(const Duration(minutes: 15))),
    });
    return '$businessId|$branchId|$id';
  }

  Future<void> requestPairing({
    required String code,
    required String deviceName,
    required String role,
  }) async {
    final parts = code.trim().split('|');
    if (parts.length != 3 || parts.any((p) => p.isEmpty)) {
      throw const FormatException('Pairing code format valid nahi.');
    }
    if (!{'pos', 'kitchen', 'display'}.contains(role)) {
      throw ArgumentError('Invalid device role.');
    }
    final businessId = parts[0];
    final branchId = parts[1];
    final inviteId = parts[2];
    final invite = _branch(businessId, branchId).collection('pairingInvites').doc(inviteId);
    final snapshot = await invite.get();
    final data = snapshot.data();
    if (!snapshot.exists || data == null || data['status'] != 'open') {
      throw StateError('Pairing invitation invalid ya use ho chuki hai.');
    }
    final expiry = data['expiresAt'];
    if (expiry is! Timestamp || !expiry.toDate().isAfter(DateTime.now())) {
      throw StateError('Pairing invitation expire ho chuki hai.');
    }
    await _branch(businessId, branchId).collection('pairingRequests').doc(_uid).set({
      'uid': _uid,
      'inviteId': inviteId,
      'deviceName': deviceName.trim().isEmpty ? 'POS device' : deviceName.trim(),
      'requestedRole': role,
      'status': 'pending',
      'requestedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<List<Map<String, dynamic>>> pendingRequests({
    required String businessId,
    required String branchId,
  }) async {
    await _requireOwner(businessId);
    final result = await _branch(businessId, branchId)
        .collection('pairingRequests')
        .where('status', isEqualTo: 'pending')
        .get();
    return result.docs.map((d) => {'id': d.id, ...d.data()}).toList();
  }

  Future<void> approveRequest({
    required String businessId,
    required String branchId,
    required String deviceUid,
  }) async {
    await _requireOwner(businessId);
    final branch = _branch(businessId, branchId);
    final request = branch.collection('pairingRequests').doc(deviceUid);
    final inviteCollection = branch.collection('pairingInvites');
    await _firestore.runTransaction((tx) async {
      final req = await tx.get(request);
      if (!req.exists || req.data()?['status'] != 'pending') {
        throw StateError('Pending device request nahi mili.');
      }
      final inviteId = req.data()?['inviteId'];
      if (inviteId is! String) throw const FormatException('Pairing invite reference missing.');
      final invite = await tx.get(inviteCollection.doc(inviteId));
      if (!invite.exists || invite.data()?['status'] != 'open') {
        throw StateError('Pairing invitation ab available nahi.');
      }
      final expiry = invite.data()?['expiresAt'];
      if (expiry is! Timestamp || !expiry.toDate().isAfter(DateTime.now())) {
        throw StateError('Pairing invitation expire ho chuki hai.');
      }
      final member = _business(businessId).collection('members').doc(deviceUid);
      tx.set(member, {
        'uid': deviceUid,
        'role': req.data()?['requestedRole'] ?? 'pos',
        'branchIds': FieldValue.arrayUnion([branchId]),
        'deviceName': req.data()?['deviceName'] ?? 'Paired device',
        'approvedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      tx.update(request, {'status': 'approved', 'approvedAt': FieldValue.serverTimestamp()});
      tx.update(inviteCollection.doc(inviteId), {'status': 'used', 'usedBy': deviceUid});
    });
  }

  Future<int> syncBranch({
    required String businessId,
    required String branchId,
    required String localDeviceId,
    required SyncRepository repository,
  }) async {
    await _requireMember(businessId, branchId);
    await repository.enqueueLoggedChanges(
      deviceId: localDeviceId,
      branchId: branchId,
      limit: 100,
    );
    final events = await repository.pending(localDeviceId, limit: 100);
    final uid = _uid;
    if (events.isNotEmpty) {
      final batch = _firestore.batch();
      final collection = _branch(businessId, branchId).collection('events');
      for (final event in events) {
        final eventId = event['event_uuid']! as String;
        batch.set(collection.doc(eventId), {
          'eventUuid': eventId,
          'aggregateType': event['aggregate_type'],
          'aggregateId': event['aggregate_id'],
          'branchId': branchId,
          'payloadJson': event['payload_json'],
          'createdAt': event['created_at'],
          'sourceDeviceId': localDeviceId,
          'sourceDeviceUid': uid,
          'publishedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      await repository.markSynced(events.map((e) => e['event_uuid']! as String));
    }

    final collection = _branch(businessId, branchId).collection('events');
    final preferences = await SharedPreferences.getInstance();
    final cursorTimeKey = 'pos_pro_cloud_cursor_time_${businessId}_${branchId}';
    final cursorIdKey = 'pos_pro_cloud_cursor_id_${businessId}_${branchId}';
    final savedCursorTime = preferences.getString(cursorTimeKey);
    final savedCursorId = preferences.getString(cursorIdKey);
    Query<Map<String, dynamic>> query = collection
        .orderBy('publishedAt')
        .orderBy(FieldPath.documentId)
        .limit(100);
    if (savedCursorTime != null && savedCursorId != null) {
      query = query.startAfter([
        Timestamp.fromDate(DateTime.parse(savedCursorTime)),
        savedCursorId,
      ]);
    }
    QueryDocumentSnapshot<Map<String, dynamic>>? cursor;
    var received = 0;
    while (true) {
      final page = await (cursor == null ? query : query.startAfterDocument(cursor)).get();
      if (page.docs.isEmpty) break;
      final bySource = <String, List<Map<String, Object?>>>{};
      for (final doc in page.docs) {
        final data = doc.data();
        final sourceUid = data['sourceDeviceUid'];
        final sourceId = data['sourceDeviceId'];
        if (sourceUid == uid || sourceId is! String || sourceId.isEmpty) continue;
        final event = <String, Object?>{
          'eventUuid': data['eventUuid'],
          'aggregateType': data['aggregateType'],
          'aggregateId': data['aggregateId'],
          'payloadJson': data['payloadJson'],
          'createdAt': data['createdAt'],
        };
        (bySource[sourceId] ??= []).add(event);
      }
      for (final entry in bySource.entries) {
        final accepted = await repository.acceptTransportEvents(
          entry.key, branchId, entry.value,
        );
        received += accepted.length;
      }
      final lastDocument = page.docs.last;
      final publishedAt = lastDocument.data()['publishedAt'];
      if (publishedAt is Timestamp) {
        await preferences.setString(
          cursorTimeKey,
          publishedAt.toDate().toUtc().toIso8601String(),
        );
        await preferences.setString(cursorIdKey, lastDocument.id);
      }
      cursor = lastDocument;
      if (page.docs.length < 100) break;
    }
    return events.length + received;
  }

  Future<void> _requireOwner(String businessId) async {
    final doc = await _business(businessId).get();
    if (!doc.exists || doc.data()?['ownerUid'] != _uid) {
      throw StateError('Sirf registered cloud owner yeh action kar sakta hai.');
    }
  }

  Future<void> _requireMember(String businessId, String branchId) async {
    final doc = await _member(businessId).get();
    final data = doc.data();
    final branches = data?['branchIds'];
    if (!doc.exists || branches is! List || !branches.contains(branchId)) {
      throw StateError('Yeh device is branch ke liye owner-approved nahi hai.');
    }
  }
}
