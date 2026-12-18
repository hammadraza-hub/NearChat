import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../domain/chat.dart';
import '../domain/media.dart';
import 'bluetooth_mesh_router.dart';
import 'frames.dart';
import 'mesh_chat_messages.dart';

typedef MeshMediaComplete =
    void Function(
      Conversation conversation,
      Peer sender,
      String id,
      Attachment attachment,
      Uint8List bytes,
    );

/// Bounded, in-memory image and audio transfers over verified mesh sessions.
/// Link acceptance is not a delivery receipt. The caller owns the admission
/// protocol, session verification, chat persistence and delivery receipts.
class MeshMediaTransfers {
  MeshMediaTransfers({
    required this.localId,
    required this.sendEncrypted,
    required this.lookup,
    required this.isBlocked,
    required this.isActive,
    required this.onComplete,
    this.timeout = const Duration(minutes: 2),
    this.onProgress,
    this.onDiscard,
    this.sendWindow,
  });

  factory MeshMediaTransfers.withRouter({
    required String localId,
    required BluetoothMeshRouter router,
    required MeshChatLookup lookup,
    required bool Function(String) isBlocked,
    required bool Function() isActive,
    required MeshMediaComplete onComplete,
  }) => MeshMediaTransfers(
    localId: localId,
    sendEncrypted: router.send,
    lookup: lookup,
    isBlocked: isBlocked,
    isActive: isActive,
    onComplete: onComplete,
  );

  final String localId;
  final Future<void> Function(String, Packet) sendEncrypted;
  final MeshChatLookup lookup;
  final bool Function(String) isBlocked;
  final bool Function() isActive;
  final MeshMediaComplete onComplete;
  final Duration timeout;
  final void Function()? onDiscard;
  final Future<void> Function(String peer, Packet packet, int expected)?
  sendWindow;
  final void Function(Conversation chat, String origin, String id, int offset)?
  onProgress;
  final _versions = <String, int>{};
  double? progressFor(Conversation chat) =>
      _incoming.values.where((t) => t.chat == chat).firstOrNull?.file.progress;
  final _incoming = <String, _MeshIncoming>{};
  final _timers = <String, Timer>{};
  final _completed = <String>{};
  final _outgoing = <String, Future<void>>{};
  int _generation = 0;
  static final _id = RegExp(r'^[0-9a-f]{32}$');
  static const maxIncoming = 4;

  Future<Map<String, bool>> send(
    Conversation conversation, {
    required String id,
    required Attachment attachment,
    required Uint8List bytes,
    Set<String> skip = const {},
    void Function(String recipient, int sentBytes, int totalBytes)? onProgress,
  }) async {
    if (!_id.hasMatch(id) ||
        conversation.demo ||
        (conversation.isGroup && !_id.hasMatch(conversation.id))) {
      throw const FormatException('Invalid media transfer.');
    }
    attachment.check(bytes);
    final recipients = conversation.members
        .map((peer) => peer.id)
        .where((peer) => peer != localId)
        .toSet();
    if ((!conversation.isGroup && recipients.length != 1) ||
        (conversation.isGroup && recipients.length < 2) ||
        recipients.any((peer) => peer.isEmpty || isBlocked(peer)) ||
        !isActive()) {
      throw StateError('The conversation is unavailable or blocked.');
    }
    final generation = _generation;
    final results = await Future.wait([
      for (final recipient in recipients)
        if (!skip.contains(recipient))
          () async {
            final version = _versions[recipient];
            try {
              final task = (_outgoing[recipient] ?? Future<void>.value()).then((
                _,
              ) async {
                Future<void> write(Packet packet) async {
                  if (generation != _generation ||
                      version != _versions[recipient] ||
                      !isActive() ||
                      isBlocked(recipient)) {
                    throw StateError('Transfer interrupted.');
                  }
                  final offset = packet['t'] == 'meshFile'
                      ? 0
                      : (packet['offset'] as int) + chunkSize;
                  if (sendWindow != null &&
                      offset < bytes.length &&
                      offset % (chunkSize * 4) == 0) {
                    await sendWindow!(recipient, packet, offset);
                  } else {
                    await sendEncrypted(recipient, packet);
                  }
                }

                await write({
                  't': 'meshFile',
                  'id': id,
                  'file': attachment.toJson(),
                  if (conversation.isGroup) 'group': conversation.id,
                });
                for (
                  var offset = 0;
                  offset < bytes.length;
                  offset += chunkSize
                ) {
                  final end = (offset + chunkSize).clamp(0, bytes.length);
                  await write({
                    't': 'meshChunk',
                    'id': id,
                    'offset': offset,
                    'data': base64Encode(
                      Uint8List.sublistView(bytes, offset, end),
                    ),
                  });
                  if (generation != _generation ||
                      version != _versions[recipient] ||
                      !isActive() ||
                      isBlocked(recipient)) {
                    throw StateError('Transfer interrupted.');
                  }
                  onProgress?.call(recipient, end, bytes.length);
                }
              });
              _outgoing[recipient] = task.catchError((Object _) {});
              await task;
              return MapEntry(recipient, true);
            } catch (_) {
              return MapEntry(recipient, false);
            }
          }(),
    ]);
    return Map.fromEntries(results);
  }

  /// Call only after the packet was authenticated and decrypted for this peer.
  void receive(String origin, Packet packet) {
    if (!isActive() ||
        origin.isEmpty ||
        origin == localId ||
        isBlocked(origin)) {
      return;
    }
    final kind = packet['t'], id = packet['id'];
    if ((kind != 'meshFile' && kind != 'meshChunk') ||
        id is! String ||
        !_id.hasMatch(id)) {
      return;
    }
    final key = '$origin:$id';
    if (_completed.contains(key)) return;
    try {
      if (kind == 'meshFile') {
        if (!_incoming.containsKey(key) && _incoming.length >= maxIncoming) {
          return;
        }
        final group = packet['group'];
        if (group != null && (group is! String || !_id.hasMatch(group))) return;
        final chat = lookup(group as String?, origin);
        if (chat == null ||
            chat.demo ||
            chat.isGroup != (group != null) ||
            (group != null && chat.id != group) ||
            chat.members.any((peer) => isBlocked(peer.id))) {
          return;
        }
        final matching = chat.members
            .where((peer) => peer.id == origin)
            .toList();
        if (matching.length != 1 ||
            (!chat.isGroup &&
                chat.members.where((peer) => peer.id != localId).length != 1)) {
          return;
        }
        final file = packet['file'];
        if (file is! Map) return;
        final asset = Attachment.from(file);
        if (asset.mime == webVoiceMime) return;
        _incoming[key] = _MeshIncoming(
          chat,
          matching.single,
          IncomingMedia(id, asset, matching.single.name),
        );
      } else {
        final transfer = _incoming[key];
        if (transfer == null) return;
        if (!identical(
              lookup(transfer.chat.isGroup ? transfer.chat.id : null, origin),
              transfer.chat,
            ) ||
            transfer.chat.members.any((peer) => isBlocked(peer.id))) {
          _discard(key);
          return;
        }
        if (transfer.file.append(packet['offset'] as int, packet['data'])) {
          _discard(key);
          _completed.add(key);
          while (_completed.length > 512) {
            _completed.remove(_completed.first);
          }
          onComplete(
            transfer.chat,
            transfer.peer,
            id,
            transfer.file.asset,
            transfer.file.bytes,
          );
          return;
        }
      }
      final item = _incoming[key]!;
      onProgress?.call(item.chat, origin, id, item.file.filled);
      _timers.remove(key)?.cancel();
      _timers[key] = Timer(timeout, () => _discard(key));
    } catch (_) {
      _discard(key);
    }
  }

  void _discard(String key) {
    _timers.remove(key)?.cancel();
    if (_incoming.remove(key) != null) onDiscard?.call();
  }

  void allowRetry(String peer, String id) => _completed.remove('$peer:$id');

  void disconnect(String peer) {
    _versions[peer] = (_versions[peer] ?? 0) + 1;
    _outgoing.remove(peer);
    for (final e in _incoming.entries.toList()) {
      if (e.value.chat.members.any((p) => p.id == peer)) _discard(e.key);
    }
  }

  /// On a route/session loss discard partial transfers; never replay them.
  void clear() {
    _generation++;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _incoming.clear();
    _completed.clear();
    _outgoing.clear();
    _versions.clear();
  }
}

class _MeshIncoming {
  _MeshIncoming(this.chat, this.peer, this.file);
  final Conversation chat;
  final Peer peer;
  final IncomingMedia file;
}
