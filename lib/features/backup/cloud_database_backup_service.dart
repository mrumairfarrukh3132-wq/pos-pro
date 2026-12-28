import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';

/// Owner-only SQLite backup stored in Firestore document chunks (no paid
/// Firebase Storage dependency). Each chunk remains below Firestore's limit.
class CloudDatabaseBackupService {
  CloudDatabaseBackupService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  static const int _chunkBytes = 360 * 1024;
  static const int _maxCompressedBytes = 24 * 1024 * 1024;
  static const int _maxOriginalBytes = 80 * 1024 * 1024;
  static const _uuid = Uuid();

  CollectionReference<Map<String, dynamic>> _backups(String businessId) =>
      _firestore.collection('businesses').doc(businessId).collection('cloudBackups');

  String get _uid {
    final value = _auth.currentUser?.uid;
    if (value == null) throw StateError('Firebase device identity is not ready.');
    return value;
  }

  Future<void> _requireOwner(String businessId) async {
    final business = await _firestore.collection('businesses').doc(businessId).get();
    if (!business.exists || business.data()?['ownerUid'] != _uid) {
      throw StateError('Cloud database backup sirf registered owner bana ya restore kar sakta hai.');
    }
  }

  Future<String> createBackup({
    required String databasePath,
    required String businessId,
    required String branchId,
  }) async {
    await _requireOwner(businessId);
    final source = File(databasePath);
    if (!await source.exists()) throw StateError('Local POS PRO database nahi mili.');
    final original = await source.readAsBytes();
    if (original.isEmpty || original.length > _maxOriginalBytes) {
      throw StateError('Database backup 80 MB se zyada hai ya empty hai.');
    }
    final compressed = Uint8List.fromList(gzip.encode(original));
    if (compressed.length > _maxCompressedBytes) {
      throw StateError('Compressed cloud backup 24 MB se zyada hai. Local backup use karein.');
    }
    final backupId = _uuid.v4();
    final chunks = <Uint8List>[];
    for (var offset = 0; offset < compressed.length; offset += _chunkBytes) {
      final end = (offset + _chunkBytes < compressed.length)
          ? offset + _chunkBytes : compressed.length;
      chunks.add(Uint8List.fromList(compressed.sublist(offset, end)));
    }
    final reference = _backups(businessId).doc(backupId);
    await reference.set({
      'backupId': backupId,
      'ownerUid': _uid,
      'branchId': branchId,
      'status': 'uploading',
      'schemaVersion': PosDatabase.schemaVersion,
      'createdAt': FieldValue.serverTimestamp(),
      'originalBytes': original.length,
      'compressedBytes': compressed.length,
      'chunkCount': chunks.length,
      'sha256': sha256.convert(compressed).toString(),
    });
    try {
      for (var start = 0; start < chunks.length; start += 10) {
        final batch = _firestore.batch();
        final end = (start + 10 < chunks.length) ? start + 10 : chunks.length;
        for (var index = start; index < end; index++) {
          batch.set(reference.collection('chunks').doc(index.toString().padLeft(4, '0')), {
            'backupId': backupId,
            'index': index,
            'data': base64Encode(chunks[index]),
          });
        }
        await batch.commit();
      }
      await reference.update({
        'status': 'ready',
        'completedAt': FieldValue.serverTimestamp(),
      });
      return backupId;
    } catch (_) {
      await reference.update({'status': 'failed'}).catchError((_) {});
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> listBackups({
    required String businessId,
    required String branchId,
  }) async {
    await _requireOwner(businessId);
    final snapshot = await _backups(businessId)
        .where('branchId', isEqualTo: branchId)
        .get();
    final ready = snapshot.docs
        .where((doc) => doc.data()['status'] == 'ready')
        .toList()
      ..sort((a, b) {
        final aTime = a.data()['createdAt'];
        final bTime = b.data()['createdAt'];
        if (aTime is! Timestamp || bTime is! Timestamp) return 0;
        return bTime.compareTo(aTime);
      });
    return ready.take(20)
        .map((doc) => {'id': doc.id, ...doc.data()})
        .toList();
  }

  Future<File> downloadBackup({
    required String businessId,
    required String branchId,
    required String backupId,
    required Directory destination,
  }) async {
    await _requireOwner(businessId);
    final reference = _backups(businessId).doc(backupId);
    final metadataSnapshot = await reference.get();
    final metadata = metadataSnapshot.data();
    if (!metadataSnapshot.exists || metadata == null ||
        metadata['status'] != 'ready' ||
        metadata['branchId'] != branchId ||
        metadata['ownerUid'] != _uid) {
      throw StateError('Cloud backup is branch ya owner ke liye valid nahi.');
    }
    final count = metadata['chunkCount'];
    final compressedLength = metadata['compressedBytes'];
    final originalLength = metadata['originalBytes'];
    if (count is! int || count < 1 || count > 80 ||
        compressedLength is! int || compressedLength < 1 ||
        compressedLength > _maxCompressedBytes ||
        originalLength is! int || originalLength < 1 ||
        originalLength > _maxOriginalBytes) {
      throw const FormatException('Cloud backup metadata invalid hai.');
    }
    final chunks = await reference.collection('chunks').orderBy('index').get();
    if (chunks.docs.length != count) {
      throw const FormatException('Cloud backup ke tamam chunks available nahi.');
    }
    final compressed = BytesBuilder(copy: false);
    for (var index = 0; index < chunks.docs.length; index++) {
      final data = chunks.docs[index].data();
      if (data['index'] != index || data['backupId'] != backupId ||
          data['data'] is! String) {
        throw const FormatException('Cloud backup chunk sequence invalid hai.');
      }
      compressed.add(base64Decode(data['data'] as String));
    }
    final compressedBytes = compressed.takeBytes();
    if (compressedBytes.length != compressedLength ||
        sha256.convert(compressedBytes).toString() != metadata['sha256']) {
      throw const FormatException('Cloud backup checksum match nahi hua.');
    }
    final restored = Uint8List.fromList(gzip.decode(compressedBytes));
    if (restored.length != originalLength) {
      throw const FormatException('Cloud backup file size mismatch hai.');
    }
    final file = File('${destination.path}/pos_pro_cloud_restore_$backupId.db');
    await file.writeAsBytes(restored, flush: true);
    return file;
  }
}
