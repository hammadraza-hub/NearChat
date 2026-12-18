import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/bluetooth_mesh_router.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/mesh_cipher.dart';

class FakeRadio implements Radio {
  final peers = <String, FakeRadio>{};
  final observed = <String>[];
  late Receive receive;
  late void Function(String) lost;
  bool active = false;

  @override
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) onLost,
  ) async {
    receive = onPacket;
    lost = onLost;
    active = true;
  }

  @override
  Future<void> join(String link) async {
    if (!active || peers[link]?.active != true) throw StateError('Not live');
  }

  @override
  Future<void> send(String link, Packet packet) async {
    final remote = peers[link];
    if (!active || remote?.active != true) throw StateError('Not live');
    observed.add(jsonEncode(packet));
    final wire = frames(packet).expand(FrameDecoder().add).single;
    remote!.receive(
      peers.entries.firstWhere((e) => e.value == remote).key,
      wire,
    );
  }

  @override
  Future<void> stop() async {
    active = false;
  }
}

void main() {
  test(
    'routes encrypted messages across approved Bluetooth links only',
    () async {
      final radios = {
        for (final id in ['a', 'b', 'c']) id: FakeRadio(),
      };
      // Physical link IDs are local to a radio; these pairs use the same name.
      radios['a']!.peers['ab'] = radios['b']!;
      radios['b']!.peers['ab'] = radios['a']!;
      radios['b']!.peers['bc'] = radios['c']!;
      radios['c']!.peers['bc'] = radios['b']!;
      final key = SecretKey(List<int>.filled(32, 41));
      final ciphers = {'a': MeshCipher(key), 'c': MeshCipher(key)};
      final delivered = <String, List<Packet>>{
        for (final id in radios.keys) id: [],
      };
      final errors = <Object>[];
      final nodes = <String, BluetoothMeshRouter>{};
      for (final id in radios.keys) {
        nodes[id] = BluetoothMeshRouter(
          radio: radios[id]!,
          localId: id,
          sessionFor: (peer) =>
              ((id == 'a' && peer == 'c') || (id == 'c' && peer == 'a'))
              ? ciphers[id]
              : null,
          onDirectPacket: (_, _) {},
          onFound: (_) {},
          onLost: (_) {},
          onDeliver: (_, packet) => delivered[id]!.add(packet),
          onError: errors.add,
        );
        await nodes[id]!.start();
      }
      await nodes['a']!.join('ab');
      await nodes['b']!.join('ab');
      await nodes['b']!.join('bc');
      await nodes['c']!.join('bc');
      nodes['a']!.approveLink('ab');
      nodes['b']!.approveLink('ab');
      nodes['c']!.approveLink('bc');

      // B cannot forward to C until B has explicitly approved that live link.
      await nodes['a']!.send('c', {'t': 'msg', 'text': 'not delivered'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(delivered['c'], isEmpty);
      nodes['b']!.approveLink('bc');
      await nodes['a']!.send('c', {'t': 'msg', 'text': 'secret message'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(delivered['c']!.single['text'], 'secret message');
      expect(delivered['b'], isEmpty);
      expect(radios['b']!.observed.join(), isNot(contains('secret message')));
      expect(errors, isEmpty);

      // Disconnection revokes approval; a new physical connection cannot reuse it.
      radios['b']!.lost('bc');
      await nodes['b']!.join('bc');
      await nodes['a']!.send('c', {'t': 'msg', 'text': 'after disconnect'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(delivered['c'], hasLength(1));
      expect(nodes['b']!.approvedLinks, isNot(contains('bc')));
      for (final node in nodes.values) {
        await node.stop();
      }
    },
  );

  test('admission is direct and only a live link can be approved', () async {
    final radio = FakeRadio();
    final admission = <Packet>[];
    final router = BluetoothMeshRouter(
      radio: radio,
      localId: 'a',
      sessionFor: (_) => null,
      onDirectPacket: (_, packet) => admission.add(packet),
      onFound: (_) {},
      onLost: (_) {},
      onDeliver: (_, _) {},
      onError: (_) {},
    );
    await router.start();
    expect(() => router.approveLink('guest'), throwsStateError);
    radio.receive('guest', {'t': 'ask'});
    expect(admission.single['t'], 'ask');
    router.approveLink('guest');
    expect(router.approvedLinks, contains('guest'));
    radio.lost('');
    expect(router.liveLinks, isEmpty);
    expect(router.approvedLinks, isEmpty);
    await router.stop();
  });
}
