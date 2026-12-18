import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/mesh_handshake.dart';

void main() {
  test(
    'verified peers derive a common key and exchange encrypted packets',
    () async {
      final alice = await MeshHandshake.create('alice');
      final bob = await MeshHandshake.create('bob');
      final a = await alice.prepare('bob', bob.publicKey);
      final b = await bob.prepare('alice', alice.publicKey);
      expect(a.safetyCode, b.safetyCode);
      expect(() => a.confirm('wrong'), throwsStateError);
      final sender = a.confirm(a.safetyCode);
      final receiver = b.confirm(b.safetyCode);
      final packet = await sender.seal('alice', 'bob', {'text': 'private'});
      expect(await receiver.open('alice', 'bob', packet), {'text': 'private'});
      expect(() => a.confirm(a.safetyCode), throwsStateError);
      await expectLater(alice.prepare('bob', bob.publicKey), throwsStateError);
    },
  );

  test('a substituted key produces a different safety code', () async {
    final alice = await MeshHandshake.create('alice');
    final bob = await MeshHandshake.create('bob');
    final attacker = await MeshHandshake.create('attacker');
    final a = await alice.prepare('bob', attacker.publicKey);
    final b = await bob.prepare('alice', alice.publicKey);
    expect(a.safetyCode, isNot(b.safetyCode));
  });
}
