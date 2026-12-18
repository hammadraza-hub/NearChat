import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/mesh_chat_messages.dart';
import 'package:nearchat/services/mesh_cipher.dart';
import 'package:nearchat/services/mesh_network.dart';

void main() {
  const room = '0123456789abcdef0123456789abcdef';
  const msg1 = '11111111111111111111111111111111';
  const msg2 = '22222222222222222222222222222222';

  test(
    'private and group messages cross the mesh with per-peer keys',
    () async {
      final links = <String, Set<String>>{
        'a': {'b'},
        'b': {'a', 'c'},
        'c': {'b'},
      };
      final group = {
        for (final id in links.keys)
          id: Conversation(
            id: room,
            title: 'Group',
            isGroup: true,
            members: [
              for (final other in links.keys.where((other) => other != id))
                Peer(other, other.toUpperCase()),
            ],
          ),
      };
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
      final received = <String, List<String>>{
        for (final id in links.keys) id: [],
      };
      final networks = <String, MeshNetwork>{};
      final chats = <String, MeshChatMessages>{};
      final ciphers = <String, MeshCipher>{};
      MeshCipher cipher(String local, String remote) {
        final pair = [local, remote]..sort();
        final key = pair.join() == 'ab'
            ? 11
            : pair.join() == 'ac'
            ? 12
            : 13;
        return ciphers.putIfAbsent(
          '$local:$remote',
          () => MeshCipher(SecretKey(List<int>.filled(32, key))),
        );
      }

      final wire = <String>[];
      for (final id in links.keys) {
        networks[id] = MeshNetwork(
          localId: id,
          approvedLinks: () => links[id]!,
          sessionFor: (peer) => cipher(id, peer),
          write: (peer, packet) async {
            wire.add(jsonEncode(packet));
            final parsed = frames(packet).expand(FrameDecoder().add).single;
            await networks[peer]!.receive(id, parsed);
          },
          deliver: (origin, packet) => chats[id]!.receive(origin, packet),
        );
        chats[id] = MeshChatMessages(
          localId: id,
          sendEncrypted: networks[id]!.send,
          lookup: (groupId, sender) {
            if (groupId == room) return group[id];
            if (groupId == null && id == 'a' && sender == 'c') return directA;
            if (groupId == null && id == 'c' && sender == 'a') return directC;
            return null;
          },
          isBlocked: (_) => false,
          onMessage: (_, sender, _, text) =>
              received[id]!.add('${sender.id}:$text'),
        );
      }
      final direct = await chats['a']!.sendText(
        directA,
        messageId: msg1,
        text: 'private text',
      );
      expect(direct, {'c': true});
      expect(received['c'], ['a:private text']);
      expect(received['b'], isEmpty);
      final result = await chats['a']!.sendText(
        group['a']!,
        messageId: msg2,
        text: 'group text',
      );
      expect(result, {'b': true, 'c': true});
      expect(received['b'], ['a:group text']);
      expect(received['c'], ['a:private text', 'a:group text']);
      expect(wire.join(), isNot(contains('private text')));
      expect(wire.join(), isNot(contains('group text')));
    },
  );

  test(
    'unknown, blocked or duplicate group senders do not create messages',
    () {
      final got = <String>[];
      var blocked = false;
      final group = Conversation(
        id: room,
        title: 'Group',
        isGroup: true,
        members: [const Peer('alice', 'Alice'), const Peer('bob', 'Bob')],
      );
      final chat = MeshChatMessages(
        localId: 'me',
        sendEncrypted: (_, _) async {},
        lookup: (id, _) => id == room ? group : null,
        isBlocked: (id) => blocked && id == 'alice',
        onMessage: (_, peer, _, text) => got.add('${peer.name}:$text'),
      );
      final packet = {
        't': 'chatText',
        'id': msg1,
        'group': room,
        'text': 'hello',
      };
      chat.receive('stranger', packet);
      blocked = true;
      chat.receive('alice', packet);
      blocked = false;
      chat.receive('alice', packet);
      chat.receive('alice', packet);
      expect(got, ['Alice:hello']);
    },
  );

  test('returns individual send failures without claiming delivery', () async {
    final chat = MeshChatMessages(
      localId: 'me',
      sendEncrypted: (peer, _) async {
        if (peer == 'bob') throw StateError('offline');
      },
      lookup: (_, _) => null,
      isBlocked: (_) => false,
      onMessage: (_, _, _, _) {},
    );
    final group = Conversation(
      id: room,
      title: 'Group',
      isGroup: true,
      members: [const Peer('alice', 'Alice'), const Peer('bob', 'Bob')],
    );
    final result = await chat.sendText(group, messageId: msg1, text: 'hello');
    expect(result, {'alice': true, 'bob': false});
  });
}
