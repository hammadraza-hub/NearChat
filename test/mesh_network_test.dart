import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/mesh_cipher.dart';
import 'package:nearchat/services/mesh_network.dart';

void main() {
  test('text, media frames and receipts cross multiple live links', () async {
    final nodes = <String, MeshNetwork>{};
    final links = <String, Set<String>>{
      'a': {'b'},
      'b': {'a', 'c'},
      'c': {'b', 'd'},
      'd': {'c'},
    };
    final received = <String, List<(String, Packet)>>{
      for (final id in links.keys) id: [],
    };
    final key = SecretKey(List<int>.filled(32, 42));
    final sessions = {'a': MeshCipher(key), 'd': MeshCipher(key)};
    final observed = <String>[];
    for (final id in links.keys) {
      nodes[id] = MeshNetwork(
        localId: id,
        approvedLinks: () => links[id]!,
        sessionFor: (peer) =>
            (id == 'a' && peer == 'd') || (id == 'd' && peer == 'a')
            ? sessions[id]
            : null,
        write: (peer, packet) async {
          observed.add(jsonEncode(packet));
          // Exercise the same JSON framing used by Bluetooth links.
          final decoded = frames(packet).expand(FrameDecoder().add).single;
          await nodes[peer]!.receive(id, decoded);
        },
        deliver: (origin, packet) => received[id]!.add((origin, packet)),
      );
    }
    await nodes['a']!.send('d', {'t': 'msg', 'id': 'm', 'text': 'hello'});
    final media = Uint8List.fromList(List<int>.generate(2048, (i) => i % 256));
    await nodes['a']!.send('d', {
      't': 'file',
      'id': 'm',
      'file': {'size': 2048},
    });
    await nodes['a']!.send('d', {
      't': 'chunk',
      'id': 'm',
      'offset': 0,
      'data': media,
    });
    await nodes['d']!.send('a', {'t': 'ack', 'id': 'm'});
    await nodes['d']!.send('a', {'t': 'read', 'id': 'm'});
    expect(received['d']!.map((e) => e.$2['t']), ['msg', 'file', 'chunk']);
    expect(base64Decode(received['d']!.last.$2['data']), media);
    expect(received['a']!.map((e) => e.$2['t']), ['ack', 'read']);
    expect(received['b'], isEmpty);
    expect(received['c'], isEmpty);
    expect(observed.every((frame) => !frame.contains('hello')), isTrue);

    // A broken route does not queue a packet for delivery after reconnect.
    links['b']!.remove('c');
    await nodes['a']!.send('d', {'t': 'msg', 'id': 'lost', 'text': 'offline'});
    links['b']!.add('c');
    expect(received['d'], hasLength(3));
  });

  test('cipher rejects tampering, wrong endpoints and replay', () async {
    final secret = SecretKey(List<int>.filled(32, 7));
    final sender = MeshCipher(secret), receiver = MeshCipher(secret);
    final sealed = await sender.seal('alice', 'bob', {'text': 'private'});
    final modified = Map<String, dynamic>.of(sealed);
    final body = base64Decode(modified['body'] as String);
    body[0] ^= 1;
    modified['body'] = base64Encode(body);
    await expectLater(
      receiver.open('alice', 'bob', modified),
      throwsA(anything),
    );
    await expectLater(
      receiver.open('mallory', 'bob', sealed),
      throwsA(anything),
    );
    expect(await receiver.open('alice', 'bob', sealed), {'text': 'private'});
    await expectLater(receiver.open('alice', 'bob', sealed), throwsStateError);
  });

  test('sending without an authenticated key fails closed', () async {
    var writes = 0;
    final network = MeshNetwork(
      localId: 'a',
      approvedLinks: () => {'b'},
      sessionFor: (_) => null,
      write: (_, _) async => writes++,
      deliver: (_, _) {},
    );
    await expectLater(network.send('b', {'t': 'msg'}), throwsStateError);
    expect(writes, 0);
  });

  test('concurrent media frames stay ordered on a live link', () async {
    final key = SecretKey(List<int>.filled(32, 8));
    final captured = <Packet>[];
    final release = Completer<void>();
    final network = MeshNetwork(
      localId: 'a',
      approvedLinks: () => {'b'},
      sessionFor: (_) => MeshCipher(key),
      write: (_, packet) async {
        captured.add(packet);
        if (captured.length == 1) await release.future;
      },
      deliver: (_, _) {},
    );
    final first = network.send('c', {'t': 'file', 'id': '1'});
    final second = network.send('c', {'t': 'chunk', 'id': '1', 'offset': 0});
    await Future<void>.delayed(Duration.zero);
    expect(captured, hasLength(1));
    release.complete();
    await Future.wait([first, second]);
    final receiver = MeshCipher(key);
    expect(
      (await receiver.open('a', 'c', captured[0]['payload']))['t'],
      'file',
    );
    expect(
      (await receiver.open('a', 'c', captured[1]['payload']))['t'],
      'chunk',
    );
  });

  test('one failed link does not block another live route', () async {
    final sent = <String>[];
    final cipher = MeshCipher(SecretKey(List<int>.filled(32, 3)));
    final network = MeshNetwork(
      localId: 'a',
      approvedLinks: () => {'bad', 'good'},
      sessionFor: (_) => cipher,
      write: (link, _) async {
        if (link == 'bad') throw StateError('Disconnected');
        sent.add(link);
      },
      deliver: (_, _) {},
    );
    await network.send('peer', {'t': 'msg', 'text': 'hi'});
    expect(sent, ['good']);
  });

  test('relays reject a plaintext envelope from a connected peer', () async {
    var writes = 0;
    var deliveries = 0;
    final network = MeshNetwork(
      localId: 'relay',
      approvedLinks: () => {'a', 'b'},
      sessionFor: (_) => null,
      write: (_, _) async => writes++,
      deliver: (_, _) => deliveries++,
    );
    await network.receive('a', {
      't': 'mesh',
      'id': '0123456789abcdef0123456789abcdef',
      'from': 'alice',
      'to': 'bob',
      'hops': 3,
      'payload': {'t': 'msg', 'text': 'unencrypted'},
    });
    expect(writes, 0);
    expect(deliveries, 0);
  });

  test(
    'queued packets do not cross a disconnected and reconnected link',
    () async {
      final release = Completer<void>();
      final started = Completer<void>();
      final sent = <Packet>[];
      final cipher = MeshCipher(SecretKey(List<int>.filled(32, 13)));
      final network = MeshNetwork(
        localId: 'a',
        approvedLinks: () => {'b'},
        sessionFor: (_) => cipher,
        write: (_, packet) async {
          sent.add(packet);
          if (sent.length == 1) {
            started.complete();
            await release.future;
          }
        },
        deliver: (_, _) {},
      );
      final first = network.send('c', {'t': 'msg', 'text': 'first'});
      final second = network.send('c', {'t': 'msg', 'text': 'second'});
      // Observe the failure before releasing the first send.
      final secondResult = expectLater(second, throwsStateError);
      await started.future;
      network.linkDisconnected('b');
      release.complete();
      await first;
      await secondResult;
      expect(sent, hasLength(1));
    },
  );

  test('queued forwarding stops when its incoming link disconnects', () async {
    final release = Completer<void>();
    final started = Completer<void>();
    final written = <Packet>[];
    final cipher = MeshCipher(SecretKey(List<int>.filled(32, 17)));
    final links = <String>{'in', 'out'};
    final network = MeshNetwork(
      localId: 'relay',
      approvedLinks: () => links,
      sessionFor: (_) => cipher,
      write: (link, packet) async {
        if (link != 'out') return;
        written.add(packet);
        if (written.length == 1) {
          started.complete();
          await release.future;
        }
      },
      deliver: (_, _) {},
    );
    final first = network.send('target', {'t': 'msg'});
    await started.future;
    final payload = await MeshCipher(
      SecretKey(List<int>.filled(32, 18)),
    ).seal('source', 'target', {'t': 'msg', 'text': 'late'});
    final forward = network.receive('in', {
      't': 'mesh',
      'id': '0123456789abcdef0123456789abcdef',
      'from': 'source',
      'to': 'target',
      'hops': 3,
      'payload': payload,
    });
    final result = expectLater(forward, throwsStateError);
    links.remove('in');
    network.linkDisconnected('in');
    release.complete();
    await first;
    await result;
    expect(written, hasLength(1));
  });
}
