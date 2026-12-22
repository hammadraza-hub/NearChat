import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/pairings.dart';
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
      final invite = ChatInvite();
      final codes = {for (final id in radios.keys) id: Completer<void>()};
      final messages = <Packet>[];
      final errors = <Object>[];
      for (final id in radios.keys) {
        nodes[id] = SecureMesh(
          radio: radios[id]!,
          localId: id,
          acceptPeer: (peer) =>
              (id == 'a' && peer == 'c') || (id == 'c' && peer == 'a'),
          pairings: Pairings(id)..invitation = id == 'c' ? invite : null,
          onSession: (_) => codes[id]!.complete(),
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
      await nodes['a']!.initiate('c', invite: invite.token);
      await Future.wait([
        codes['a']!.future,
        codes['c']!.future,
      ]).timeout(const Duration(seconds: 3));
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

  test(
    'a single invitation establishes an encrypted session over two hops',
    () async {
      final links = <String, Set<String>>{
        'a': {'b'},
        'b': {'a', 'c'},
        'c': {'b'},
      };
      final networks = <String, MeshNetwork>{};
      final sessions = <String, MeshSessionExchange>{};
      final invite = ChatInvite();
      final codes = <String, Completer<void>>{
        for (final id in links.keys) id: Completer<void>(),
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
          pairings: Pairings(id)..invitation = id == 'c' ? invite : null,
          onSession: (_) => codes[id]!.complete(),
        );
      }
      await sessions['a']!.initiate('c', invite: invite.token);
      await Future.wait([
        codes['a']!.future,
        codes['c']!.future,
      ]).timeout(const Duration(seconds: 3));
      expect(seen.join(), isNot(contains(invite.token)));
      await networks['a']!.send('c', {'text': 'secret'});
      expect(deliveries['c']!.single['text'], 'secret');
      expect(deliveries['b'], isEmpty);
      expect(seen.join(), isNot(contains('secret')));
      expect(issues, isEmpty);
      for (final exchange in sessions.values) {
        exchange.clear();
      }
    },
  );

  test(
    'rejects unapproved peers and clears sessions and pending invites',
    () async {
      final sent = <Packet>[];
      var allowed = true;
      final exchange = MeshSessionExchange(
        localId: 'a',
        sendKeyExchange: (_, packet) async => sent.add(packet),
        acceptPeer: (_) => allowed,
        pairings: Pairings('a'),
        onSession: (_) {},
      );
      await exchange.initiate('b', invite: ChatInvite().token);
      expect(sent.single['phase'], 'offer');
      exchange.clear();
      expect(exchange.waiting('b'), isFalse);
      expect(exchange.sessionFor('b'), isNull);
      allowed = false;
      await expectLater(
        exchange.initiate('b', invite: ChatInvite().token),
        throwsStateError,
      );
    },
  );

  test(
    'a private invite is scoped, single use and authenticates both key offers',
    () async {
      final invite = ChatInvite(onlyPeer: 'a');
      final book = Pairings('b')..invitation = invite;
      final sent = <Packet>[];
      MeshSessionExchange node(String id, Pairings pairings) =>
          MeshSessionExchange(
            localId: id,
            pairings: pairings,
            acceptPeer: (_) => true,
            onSession: (_) {},
            sendKeyExchange: (_, packet) async => sent.add(packet),
          );
      final a = node('a', Pairings('a')), b = node('b', book);
      addTearDown(a.clear);
      addTearDown(b.clear);
      await expectLater(a.initiate('b'), throwsStateError);
      await a.initiate('b', invite: invite.token);
      final offer = sent.single;
      await b.receive('wrong', offer);
      await b.receive('a', {...offer, 'key': base64Encode(List.filled(32, 1))});
      expect(sent, hasLength(1));
      expect(book.invitation, invite);
      expect(b.sessionFor('a'), isNull);
      await b.receive('a', offer);
      expect(book.invitation, isNull);
      final answer = sent.last;
      await a.receive('b', {
        ...answer,
        'key': base64Encode(List.filled(32, 2)),
      });
      expect(a.sessionFor('b'), isNull);
      await a.receive('b', answer);
      expect(a.sessionFor('b'), isNotNull);
      b.forget('a');
      await b.receive('a', offer);
      expect(sent, hasLength(2));
      expect(b.sessionFor('a'), isNull);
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
        'auth': base64Encode(List.filled(32, 2)),
        'text': 'plaintext',
      },
    });
    expect(writes, 0);
  });
}
