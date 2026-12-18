import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/domain/media.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/mesh_cipher.dart';
import 'package:nearchat/services/mesh_media_transfers.dart';
import 'package:nearchat/services/mesh_network.dart';

void main() {
  const room = '0123456789abcdef0123456789abcdef';
  const message = '11111111111111111111111111111111';
  Uint8List image() => Uint8List.fromList([
    255,
    216,
    255,
    ...List<int>.filled(5000, 31),
    255,
    217,
  ]);
  Uint8List audio() => Uint8List.fromList([
    0,
    0,
    0,
    20,
    ...'ftyp'.codeUnits,
    ...List<int>.filled(4096, 45),
  ]);

  test('image and voice use encrypted frames over a multi-hop group', () async {
    final links = <String, Set<String>>{
      'a': {'b'},
      'b': {'a', 'c'},
      'c': {'b'},
    };
    final groups = {
      for (final id in links.keys)
        id: Conversation(
          id: room,
          title: 'Group',
          isGroup: true,
          members: [
            for (final other in links.keys.where((peer) => peer != id))
              Peer(other, other),
          ],
        ),
    };
    final networks = <String, MeshNetwork>{};
    final directA = Conversation(
      id: 'dm-c',
      title: 'C',
      members: [const Peer('c', 'C')],
    );
    final directC = Conversation(
      id: 'dm-a',
      title: 'A',
      members: [const Peer('a', 'A')],
    );
    final transfers = <String, MeshMediaTransfers>{};
    final received = <String, List<Uint8List>>{
      for (final id in links.keys) id: [],
    };
    final seenOnWire = <String>[];
    final ciphers = <String, MeshCipher>{};
    MeshCipher cipher(String local, String remote) {
      final pair = [local, remote]..sort();
      final n = pair.join() == 'ab'
          ? 10
          : pair.join() == 'ac'
          ? 11
          : 12;
      return ciphers.putIfAbsent(
        '$local:$remote',
        () => MeshCipher(SecretKey(List<int>.filled(32, n))),
      );
    }

    for (final id in links.keys) {
      networks[id] = MeshNetwork(
        localId: id,
        approvedLinks: () => links[id]!,
        sessionFor: (peer) => cipher(id, peer),
        write: (peer, packet) async {
          seenOnWire.add(jsonEncode(packet));
          await networks[peer]!.receive(
            id,
            frames(packet).expand(FrameDecoder().add).single,
          );
        },
        deliver: (origin, packet) => transfers[id]!.receive(origin, packet),
      );
      transfers[id] = MeshMediaTransfers(
        localId: id,
        sendEncrypted: networks[id]!.send,
        lookup: (group, origin) {
          if (group == room) return groups[id];
          if (group == null && id == 'c' && origin == 'a') return directC;
          return null;
        },
        isBlocked: (_) => false,
        isActive: () => true,
        onComplete: (_, _, _, _, bytes) => received[id]!.add(bytes),
      );
    }
    final photo = image(), voice = audio();
    expect(
      await transfers['a']!.send(
        groups['a']!,
        id: message,
        attachment: Attachment.describe(photoMime, photo),
        bytes: photo,
      ),
      {'b': true, 'c': true},
    );
    expect(
      await transfers['a']!.send(
        groups['a']!,
        id: '22222222222222222222222222222222',
        attachment: Attachment.describe(voiceMime, voice, seconds: 3),
        bytes: voice,
      ),
      {'b': true, 'c': true},
    );
    for (final id in ['b', 'c']) {
      expect(received[id]![0], photo);
      expect(received[id]![1], voice);
    }
    expect(
      await transfers['a']!.send(
        directA,
        id: '33333333333333333333333333333333',
        attachment: Attachment.describe(photoMime, photo),
        bytes: photo,
      ),
      {'c': true},
    );
    expect(received['c']![2], photo);
    expect(received['b'], hasLength(2));
    expect(seenOnWire.join(), isNot(contains(base64Encode(photo))));
    expect(
      seenOnWire.join(),
      isNot(contains(base64Encode(photo.sublist(0, chunkSize)))),
    );
    expect(seenOnWire.join(), isNot(contains('meshFile')));
    for (final service in transfers.values) {
      service.clear();
    }
  });

  test(
    'disconnect aborts queued transfer instead of replaying chunks',
    () async {
      final started = Completer<void>(), release = Completer<void>();
      final sent = <Packet>[];
      final service = MeshMediaTransfers(
        localId: 'a',
        sendEncrypted: (_, packet) async {
          sent.add(packet);
          started.complete();
          await release.future;
        },
        lookup: (_, _) => null,
        isBlocked: (_) => false,
        isActive: () => true,
        onComplete: (_, _, _, _, _) {},
      );
      final bytes = image();
      final chat = Conversation(
        id: 'dm',
        title: 'B',
        members: [const Peer('b', 'B')],
      );
      final pending = service.send(
        chat,
        id: message,
        attachment: Attachment.describe(photoMime, bytes),
        bytes: bytes,
      );
      await started.future;
      service.clear();
      release.complete();
      expect(await pending, {'b': false});
      expect(sent.map((packet) => packet['t']), ['meshFile']);
    },
  );

  test('missing, invalid, or blocked chunks never complete a file', () {
    var completed = 0, blocked = false;
    final chat = Conversation(
      id: 'dm',
      title: 'A',
      members: [const Peer('a', 'A')],
    );
    final service = MeshMediaTransfers(
      localId: 'b',
      sendEncrypted: (_, _) async {},
      lookup: (_, _) => chat,
      isBlocked: (_) => blocked,
      isActive: () => true,
      onComplete: (_, _, _, _, _) => completed++,
    );
    final bytes = image();
    final header = {
      't': 'meshFile',
      'id': message,
      'file': Attachment.describe(photoMime, bytes).toJson(),
    };
    service.receive('a', header);
    service.receive('a', {
      't': 'meshChunk',
      'id': message,
      'offset': 2048,
      'data': base64Encode(bytes.sublist(0, 2048)),
    });
    service.receive('a', {
      't': 'meshChunk',
      'id': message,
      'offset': 0,
      'data': base64Encode(bytes.sublist(0, 2048)),
    });
    expect(completed, 0);
    service.receive('a', header);
    blocked = true;
    service.receive('a', {
      't': 'meshChunk',
      'id': message,
      'offset': 0,
      'data': base64Encode(bytes.sublist(0, 2048)),
    });
    expect(completed, 0);
    service.clear();
  });
}
