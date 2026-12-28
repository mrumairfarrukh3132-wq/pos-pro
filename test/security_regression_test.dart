import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/features/security/security_repository.dart';

void main() {
  test('PIN hash verifies only the original PIN and is salted per creation', () {
    final first = PinHasher.hash('4826');
    final second = PinHasher.hash('4826');
    expect(first, isNot(equals('4826')));
    expect(first, isNot(equals(second)));
    expect(PinHasher.verify('4826', first), isTrue);
    expect(PinHasher.verify('4827', first), isFalse);
  });


  test('owner-assigned passwords are salted and verified securely', () {
    const password = 'Strong@Pass123';
    final first = PinHasher.hash(password);
    final second = PinHasher.hash(password);
    expect(first, isNot(equals(password)));
    expect(first, isNot(equals(second)));
    expect(PinHasher.verify(password, first), isTrue);
    expect(PinHasher.verify('Strong@Pass124', first), isFalse);
  });

  test('legacy staff hashes still verify and are marked for rehash', () {
    const salt = 'legacy-salt-1234567890';
    var bytes = utf8.encode('$salt:legacy-password');
    final key = utf8.encode(salt);
    for (var i = 0; i < 12000; i++) {
      bytes = Uint8List.fromList(Hmac(sha256, key).convert(bytes).bytes);
    }
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final legacy = '$salt:$hex';
    expect(PinHasher.verify('legacy-password', legacy), isTrue);
    expect(PinHasher.needsUpgrade(legacy), isTrue);
    expect(PinHasher.needsUpgrade(PinHasher.hash('new-password')), isFalse);
  });

  test('malformed stored PIN hashes fail closed', () {
    expect(PinHasher.verify('1234', ''), isFalse);
    expect(PinHasher.verify('1234', 'salt:not-a-hash'), isFalse);
    expect(PinHasher.verify('1234', 'only-one-part'), isFalse);
  });
}
