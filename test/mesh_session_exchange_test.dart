import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/mesh_handshake.dart';
import 'package:nearchat/services/mesh_network.dart';
import 'package:nearchat/services/mesh_session_exchange.dart';
import 'package:nearchat/services/secure_mesh.dart';
import 'bluetooth_mesh_router_test.dart' show FakeRadio;

void main() {
  test(
    'secure mesh binds radio, verification and session invalidation',
    () async {
      final radios = {
        for (final id in ['a', 'b', 'c']) id: FakeRadio(),
      };
      radios['a']!.peers['ab'] = radios['b']!;
      radios['b']!.peers['ab'] = radios['a']!;
      radios['b']!.peers['bc'] = radios['c']!;
      radios['c']!.peers['bc'] = radios['b']!;
      final nodes = <String, SecureMesh>{};
      final codes = {
        for (final id in radios.keys) id: Completer<PendingMeshSession>(),
      };
      final messages = <Packet>[];
      final errors = <Object>[];
      for (final id in radios.keys) {
        nodes[id] = SecureMesh(
          radio: radios[id]!,
          localId: id,
          acceptPeer: (peer) =>
              (id == 'a' && peer == 'c') || (id == 'c' && peer == 'a'),
          onSafetyCode: (_, pending) => codes[id]!.complete(pending),
          onDirectPacket: (_, _) {},
          onFound: (_) {},
          onLost: (_) {},
          onDeliver: (_, packet) {
            if (id == 'c') messages.add(packet);
          },
          onError: errors.add,
        );
        await nodes[id]!.start();
      }
      for (final pair in [('a', 'ab'), ('b', 'ab'), ('b', 'bc'), ('c', 'bc')]) {
        await nodes[pair.$1]!.join(pair.$2);
        nodes[pair.$1]!.approveLink(pair.$2);
      }
      await nodes['a']!.initiate('c');
      final a = await codes['a']!.future.timeout(const Duration(seconds: 3));
      final c = await codes['c']!.future.timeout(const Duration(seconds: 3));
      nodes['a']!.confirm('c', a.safetyCode);
      nodes['c']!.confirm('a', c.safetyCode);
      await nodes['a']!.send('c', {'t': 'msg', 'text': 'secret'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(messages.single['text'], 'secret');
      radios['c']!.lost('bc');
      expect(nodes['c']!.exchange.sessionFor('a'), isNull);
      expect(errors, isEmpty);
      for (final node in nodes.values) {
        await node.stop();
      }
    },
  );

  test('safety codes establish an encrypted session over two hops', () async {
    final links = <String, Set<String>>{
      'a': {'b'},
      'b': {'a', 'c'},
      'c': {'b'},
    };
    final networks = <String, MeshNetwork>{};
    final sessions = <String, MeshSessionExchange>{};
    final codes = <String, Completer<PendingMeshSession>>{
      for (final id in links.keys) id: Completer<PendingMeshSession>(),
    };
    final deliveries = <String, List<Packet>>{
      for (final id in links.keys) id: [],
    };
    final seen = <String>[];
    final issues = <Object>[];
    for (final id in links.keys) {
      networks[id] = MeshNetwork(
        localId: id,
        approvedLinks: () => links[id]!,
        sessionFor: (peer) => sessions[id]?.sessionFor(peer),
        write: (peer, packet) async {
          seen.add(jsonEncode(packet));
          await networks[peer]!.receive(
            id,
            frames(packet).expand(FrameDecoder().add).single,
          );
        },
        onKeyExchange: (origin, packet) {
          unawaited(
            sessions[id]!.receive(origin, packet).catchError((Object e) {
              issues.add(e);
            }),
          );
        },
        deliver: (_, packet) => deliveries[id]!.add(packet),
      );
      sessions[id] = MeshSessionExchange(
        localId: id,
        sendKeyExchange: networks[id]!.sendKeyExchange,
        acceptPeer: (peer) =>
            (id == 'a' && peer == 'c') || (id == 'c' && peer == 'a'),
        onSafetyCode: (_, pending) => codes[id]!.complete(pending),
      );
    }
    await sessions['a']!.initiate('c');
    final a = await codes['a']!.future.timeout(const Duration(seconds: 3));
    final c = await codes['c']!.future.timeout(const Duration(seconds: 3));
    expect(a.safetyCode, c.safetyCode);
    expect(sessions['a']!.sessionFor('c'), isNull);
    expect(sessions['c']!.sessionFor('a'), isNull);
    await expectLater(
      networks['a']!.send('c', {'text': 'secret'}),
      throwsStateError,
    );
    expect(() => sessions['a']!.confirm('c', 'WRONG'), throwsStateError);
    sessions['a']!.confirm('c', a.safetyCode);
    sessions['c']!.confirm('a', c.safetyCode);
    await networks['a']!.send('c', {'text': 'secret'});
    expect(deliveries['c']!.single['text'], 'secret');
    expect(deliveries['b'], isEmpty);
    expect(seen.join(), isNot(contains('secret')));
    expect(issues, isEmpty);
    for (final exchange in sessions.values) {
      exchange.clear();
    }
  });

  test(
    'rejects unapproved peers and clears sessions and pending codes',
    () async {
      final sent = <Packet>[];
      var allowed = true;
      final exchange = MeshSessionExchange(
        localId: 'a',
        sendKeyExchange: (_, packet) async => sent.add(packet),
        acceptPeer: (_) => allowed,
        onSafetyCode: (_, _) {},
      );
      await exchange.initiate('b');
      expect(sent.single['phase'], 'offer');
      exchange.clear();
      expect(() => exchange.confirm('b', '1234'), throwsStateError);
      allowed = false;
      await expectLater(exchange.initiate('b'), throwsStateError);
    },
  );

  test('relay rejects key offers carrying extra plaintext', () async {
    var writes = 0;
    final relay = MeshNetwork(
      localId: 'b',
      approvedLinks: () => {'a', 'c'},
      sessionFor: (_) => null,
      write: (_, _) async => writes++,
      deliver: (_, _) {},
    );
    await relay.receive('a', {
      't': 'meshKey',
      'id': '11111111111111111111111111111111',
      'from': 'a',
      'to': 'c',
      'hops': 3,
      'payload': {
        'phase': 'offer',
        'exchange': '22222222222222222222222222222222',
        'key': base64Encode(List<int>.filled(32, 1)),
        'text': 'plaintext',
      },
    });
    expect(writes, 0);
  });
}
