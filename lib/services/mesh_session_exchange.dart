import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart' show Mac;
import 'pairings.dart';
import '../domain/chat.dart';
import 'frames.dart';
import 'mesh_cipher.dart';
import 'mesh_handshake.dart';

/// The first exchange is authenticated by a private single-use QR. Subsequent
/// exchanges require the saved pair key. Names and relay links grant no access.
class MeshSessionExchange {
  MeshSessionExchange({
    required this.localId,
    required this.pairings,
    required this.sendKeyExchange,
    required this.acceptPeer,
    required this.onSession,
    this.onExpired,
    this.resuming,
    this.timeout = const Duration(seconds: 12),
  });

  final Pairings pairings;
  final String localId;
  final Future<void> Function(String peer, Packet payload) sendKeyExchange;
  final bool Function(String peer) acceptPeer;
  final void Function(String peer) onSession;
  final Duration timeout;
  final void Function(String peer)? onExpired;
  final bool Function(String peer)? resuming;
  bool waiting(String peer) => _pending.containsKey(peer);
  final _pending = <String, _Exchange>{};
  final _sessions = <String, MeshKeys>{};
  int _generation = 0;
  static final _id = RegExp(r'^[0-9a-f]{32}$');
  static const maxPending = 8;
  bool get hasCapacity => _pending.length < maxPending;

  MeshCipher? sessionFor(String peer) =>
      acceptPeer(peer) ? _sessions[peer]?.cipher : null;

  /// Only save after the peer proves possession of the new session key.
  Future<void> remember(String peer) async {
    final session = _sessions[peer];
    if (session != null && acceptPeer(peer) && pairings.saved(peer) == null) {
      await pairings.remember(peer, session.reconnect);
    }
  }

  // Bind direction, identities, fresh exchange ID and both public keys. An
  // answer is only valid for the exact offer this device sent.
  Mac _proof(
    String credential,
    String from,
    String to,
    String id,
    String offer, [
    String? answer,
  ]) {
    final message = utf8.encode(
      jsonEncode(['nearchat-pair-v2', from, to, id, offer, answer]),
    );
    return Mac(
      hashes.Hmac(
        hashes.sha256,
        base64Url.decode(credential),
      ).convert(message).bytes,
    );
  }

  Future<void> initiate(String peer, {String? invite}) async {
    final credential = pairings.saved(peer) ?? invite;
    if (!_canStart(peer) ||
        pairings.locked ||
        credential == null ||
        !ChatInvite.valid(credential)) {
      throw StateError('Scan a new private chat QR.');
    }
    final state = _Exchange(freshId(), true, credential);
    _add(peer, state);
    final generation = _generation;
    try {
      final handshake = await MeshHandshake.create(localId);
      if (!_current(peer, state, generation)) return;
      state.handshake = handshake;
      final key = base64Encode(handshake.publicKey);
      await sendKeyExchange(peer, {
        'phase': 'offer',
        'exchange': state.id,
        'key': key,
        'auth': base64Encode(
          _proof(credential, localId, peer, state.id, key).bytes,
        ),
      });
    } catch (_) {
      if (_current(peer, state, generation)) _remove(peer);
      rethrow;
    }
  }

  Future<void> receive(String peer, Packet payload) async {
    final exchange = payload['exchange'],
        phase = payload['phase'],
        key = payload['key'],
        auth = payload['auth'];
    if (!acceptPeer(peer) ||
        peer == localId ||
        payload.length != 4 ||
        exchange is! String ||
        !_id.hasMatch(exchange) ||
        key is! String ||
        key.length != 44 ||
        auth is! String ||
        auth.length != 44 ||
        (phase != 'offer' && phase != 'answer')) {
      return;
    }
    late final List<int> publicKey;
    late final Mac received;
    try {
      publicKey = base64Decode(key);
      received = Mac(base64Decode(auth));
      if (publicKey.length != 32 || received.bytes.length != 32) return;
    } on FormatException {
      return;
    }
    final generation = _generation;
    if (phase == 'offer') {
      final credential = pairings.incoming(peer);
      if (credential == null ||
          received != _proof(credential, peer, localId, exchange, key)) {
        return;
      }
      // A restarted peer can replace a suspended session after proving
      // possession of its saved credential. Leave confirmed chats alone.
      if (pairings.saved(peer) != null && resuming?.call(peer) == true) {
        _sessions.remove(peer);
      }
      final other = _pending[peer];
      if (other != null &&
          other.initiated &&
          !other.preparing &&
          localId.compareTo(peer) > 0) {
        _remove(peer);
      }
      if (!_canStart(peer)) return;
      // Claim the one-use invitation synchronously before any async work.
      if (pairings.saved(peer) == null) {
        pairings.invitation!.claimedBy = peer;
        pairings.invitation = null;
      }
      final state = _Exchange(exchange, false, credential);
      _add(peer, state);
      try {
        final handshake = await MeshHandshake.create(localId);
        if (!_current(peer, state, generation)) return;
        final keys = await handshake.prepare(peer, publicKey);
        if (!_current(peer, state, generation)) return;
        final answer = base64Encode(handshake.publicKey);
        await sendKeyExchange(peer, {
          'phase': 'answer',
          'exchange': exchange,
          'key': answer,
          'auth': base64Encode(
            _proof(credential, localId, peer, exchange, key, answer).bytes,
          ),
        });
        if (_current(peer, state, generation)) _install(peer, keys);
      } catch (_) {
        if (_current(peer, state, generation)) _remove(peer);
        rethrow;
      }
      return;
    }
    final state = _pending[peer];
    if (state == null ||
        !state.initiated ||
        state.id != exchange ||
        state.handshake == null ||
        state.preparing) {
      return;
    }
    final offer = base64Encode(state.handshake!.publicKey);
    if (received !=
        _proof(state.credential, peer, localId, exchange, offer, key)) {
      return;
    }
    state.preparing = true;
    try {
      final keys = await state.handshake!.prepare(peer, publicKey);
      if (_current(peer, state, generation)) _install(peer, keys);
    } catch (_) {
      if (_current(peer, state, generation)) _remove(peer);
      rethrow;
    }
  }

  void _install(String peer, MeshKeys keys) {
    _sessions[peer] = keys;
    _remove(peer);
    onSession(peer);
  }

  void forget(String peer) {
    _remove(peer);
    _sessions.remove(peer);
  }

  void clear() {
    _generation++;
    for (final state in _pending.values) {
      state.timer?.cancel();
    }
    _pending.clear();
    _sessions.clear();
  }

  bool _canStart(String peer) =>
      peer.isNotEmpty &&
      peer.length <= 128 &&
      peer != localId &&
      acceptPeer(peer) &&
      !_pending.containsKey(peer) &&
      !_sessions.containsKey(peer) &&
      _pending.length < maxPending;

  bool _current(String peer, _Exchange state, int generation) =>
      generation == _generation &&
      identical(_pending[peer], state) &&
      acceptPeer(peer);

  void _add(String peer, _Exchange state) {
    _pending[peer] = state;
    state.timer = Timer(timeout, () {
      if (identical(_pending[peer], state)) {
        _remove(peer);
        onExpired?.call(peer);
      }
    });
  }

  void _remove(String peer) => _pending.remove(peer)?.timer?.cancel();
}

class _Exchange {
  _Exchange(this.id, this.initiated, this.credential);
  final String credential;
  final String id;
  final bool initiated;
  MeshHandshake? handshake;
  bool preparing = false;
  Timer? timer;
}
