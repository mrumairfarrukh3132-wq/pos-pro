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

  test('malformed stored PIN hashes fail closed', () {
    expect(PinHasher.verify('1234', ''), isFalse);
    expect(PinHasher.verify('1234', 'salt:not-a-hash'), isFalse);
    expect(PinHasher.verify('1234', 'only-one-part'), isFalse);
  });
}
