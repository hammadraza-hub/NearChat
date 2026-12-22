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
      expect(a.reconnect, b.reconnect);
      final sender = a.cipher;
      final receiver = b.cipher;
      final packet = await sender.seal('alice', 'bob', {'text': 'private'});
      expect(await receiver.open('alice', 'bob', packet), {'text': 'private'});
      await expectLater(alice.prepare('bob', bob.publicKey), throwsStateError);
    },
  );

  test('a substituted key produces distinct session credentials', () async {
    final alice = await MeshHandshake.create('alice');
    final bob = await MeshHandshake.create('bob');
    final attacker = await MeshHandshake.create('attacker');
    final a = await alice.prepare('bob', attacker.publicKey);
    final b = await bob.prepare('alice', alice.publicKey);
    expect(a.reconnect, isNot(b.reconnect));
  });
}
