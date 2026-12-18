import 'dart:async';

import 'package:flutter/widgets.dart';

import '../domain/chat.dart';
import 'bluetooth_mesh_router.dart';
import 'frames.dart';

typedef MeshChatLookup = Conversation? Function(String? groupId, String sender);
typedef MeshChatIncoming =
    void Function(
      Conversation conversation,
      Peer sender,
      String messageId,
      String text,
    );

/// Text-only chat protocol for an already approved encrypted mesh.
///
/// Group participants are supplied by the locally approved conversation, not
/// by the sender. A separate encrypted packet is sent to each participant.
/// Results mean that a packet was accepted by a local link, not delivered.
class MeshChatMessages {
  MeshChatMessages({
    required this.localId,
    required this.sendEncrypted,
    required this.lookup,
    required this.isBlocked,
    required this.onMessage,
  });

  factory MeshChatMessages.withRouter({
    required String localId,
    required BluetoothMeshRouter router,
    required MeshChatLookup lookup,
    required bool Function(String) isBlocked,
    required MeshChatIncoming onMessage,
  }) => MeshChatMessages(
    localId: localId,
    sendEncrypted: router.send,
    lookup: lookup,
    isBlocked: isBlocked,
    onMessage: onMessage,
  );

  final String localId;
  final Future<void> Function(String destination, Packet packet) sendEncrypted;
  final MeshChatLookup lookup;
  final bool Function(String peerId) isBlocked;
  final MeshChatIncoming onMessage;
  final _seen = <String>{};
  static final _id = RegExp(r'^[0-9a-f]{32}$');

  Future<Map<String, bool>> sendText(
    Conversation conversation, {
    required String messageId,
    required String text,
    Set<String> skip = const {},
  }) async {
    if (!_id.hasMatch(messageId) ||
        text.trim().isEmpty ||
        text.characters.length > 1000 ||
        (conversation.isGroup && !_id.hasMatch(conversation.id))) {
      throw const FormatException('Invalid chat message.');
    }
    final recipients = conversation.members
        .map((peer) => peer.id)
        .where((peer) => peer != localId)
        .toSet();
    if (conversation.demo ||
        (!conversation.isGroup && recipients.length != 1) ||
        recipients.isEmpty ||
        (conversation.isGroup && recipients.length < 2) ||
        recipients.any((peer) => peer.isEmpty || isBlocked(peer))) {
      throw StateError('The conversation has invalid or blocked participants.');
    }
    final packet = <String, dynamic>{
      't': 'chatText',
      'id': messageId,
      'text': text,
      if (conversation.isGroup) 'group': conversation.id,
    };
    final results = await Future.wait([
      for (final peer in recipients)
        if (!skip.contains(peer))
          () async {
            try {
              await sendEncrypted(peer, Map<String, dynamic>.of(packet));
              return MapEntry(peer, true);
            } catch (_) {
              return MapEntry(peer, false);
            }
          }(),
    ]);
    return Map.fromEntries(results);
  }

  /// Called only for a packet decrypted and authenticated by MeshNetwork.
  void receive(String origin, Packet packet) {
    if (packet['t'] != 'chatText' ||
        origin.isEmpty ||
        origin == localId ||
        isBlocked(origin)) {
      return;
    }
    final id = packet['id'], text = packet['text'], group = packet['group'];
    if (id is! String ||
        !_id.hasMatch(id) ||
        text is! String ||
        text.trim().isEmpty ||
        text.characters.length > 1000 ||
        (group != null && (group is! String || !_id.hasMatch(group)))) {
      return;
    }
    final chat = lookup(group as String?, origin);
    if (chat == null ||
        chat.demo ||
        chat.isGroup != (group != null) ||
        (group != null && chat.id != group) ||
        chat.members.any((peer) => isBlocked(peer.id))) {
      return;
    }
    final members = chat.members.where((peer) => peer.id == origin).toList();
    if (members.length != 1 ||
        (!chat.isGroup &&
            chat.members.where((peer) => peer.id != localId).length != 1)) {
      return;
    }
    final key = '$origin:${group ?? 'private'}:$id';
    if (_seen.contains(key)) return;
    onMessage(chat, members.single, id, text);
    _seen.add(key);
    while (_seen.length > 1024) {
      _seen.remove(_seen.first);
    }
  }

  void clear() => _seen.clear();
}
