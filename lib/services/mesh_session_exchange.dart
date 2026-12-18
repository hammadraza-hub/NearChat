import 'dart:async';
import 'dart:convert';

import '../domain/chat.dart';
import 'frames.dart';
import 'mesh_cipher.dart';
import 'mesh_handshake.dart';

/// Experimental in-memory end-to-end key exchange over approved live links.
/// A public-key offer is unauthenticated until a user compares the safety code
/// with the intended person via an independent trusted channel.
class MeshSessionExchange {
  MeshSessionExchange({
    required this.localId,
    required this.sendKeyExchange,
    required this.acceptPeer,
    required this.onSafetyCode,
    this.onExpired,
    this.timeout = const Duration(minutes: 2),
  });

  final String localId;
  final Future<void> Function(String peer, Packet payload) sendKeyExchange;

  /// Must check a locally approved peer and any user blocks.
  final bool Function(String peer) acceptPeer;
  final void Function(String peer, PendingMeshSession pending) onSafetyCode;
  final Duration timeout;
  final void Function(String peer)? onExpired;
  bool waiting(String peer) => _pending.containsKey(peer);
  final _pending = <String, _Exchange>{};
  final _sessions = <String, MeshCipher>{};
  int _generation = 0;
  static final _id = RegExp(r'^[0-9a-f]{32}$');
  static const maxPending = 8;

  /// A non-null cipher means only that this user verified their safety code.
  MeshCipher? sessionFor(String peer) =>
      acceptPeer(peer) ? _sessions[peer] : null;

  Future<void> initiate(String peer) async {
    if (!_canStart(peer)) {
      throw StateError('Peer is unavailable or already has a session.');
    }
    final state = _Exchange(freshId(), true);
    _add(peer, state);
    final generation = _generation;
    try {
      final handshake = await MeshHandshake.create(localId);
      if (!_current(peer, state, generation)) return;
      state.handshake = handshake;
      await sendKeyExchange(peer, {
        'phase': 'offer',
        'exchange': state.id,
        'key': base64Encode(handshake.publicKey),
      });
    } catch (_) {
      if (_current(peer, state, generation)) _remove(peer);
      rethrow;
    }
  }

  Future<void> receive(String peer, Packet payload) async {
    final exchange = payload['exchange'],
        phase = payload['phase'],
        key = payload['key'];
    if (!acceptPeer(peer) ||
        peer == localId ||
        exchange is! String ||
        !_id.hasMatch(exchange) ||
        key is! String ||
        key.length != 44 ||
        (phase != 'offer' && phase != 'answer')) {
      return;
    }
    late final List<int> publicKey;
    try {
      publicKey = base64Decode(key);
      if (publicKey.length != 32) return;
    } on FormatException {
      return;
    }
    final generation = _generation;
    if (phase == 'offer') {
      // If both users tap Verify at once, keep the smaller ID's offer.
      final other = _pending[peer];
      if (other != null &&
          other.initiated &&
          other.pending == null &&
          localId.compareTo(peer) > 0) {
        _remove(peer);
      }
      if (!_canStart(peer)) return;
      final state = _Exchange(exchange, false);
      _add(peer, state);
      try {
        final handshake = await MeshHandshake.create(localId);
        if (!_current(peer, state, generation)) return;
        final pending = await handshake.prepare(peer, publicKey);
        if (!_current(peer, state, generation)) return;
        state.pending = pending;
        await sendKeyExchange(peer, {
          'phase': 'answer',
          'exchange': exchange,
          'key': base64Encode(handshake.publicKey),
        });
        if (_current(peer, state, generation) && acceptPeer(peer)) {
          onSafetyCode(peer, pending);
        }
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
        state.pending != null ||
        state.preparing) {
      return;
    }
    state.preparing = true;
    try {
      final pending = await state.handshake!.prepare(peer, publicKey);
      if (!_current(peer, state, generation)) return;
      state.pending = pending;
      if (acceptPeer(peer)) onSafetyCode(peer, pending);
    } catch (_) {
      if (_current(peer, state, generation)) _remove(peer);
      rethrow;
    }
  }

  /// Call only after independently comparing with the intended person.
  MeshCipher confirm(String peer, String code) {
    final state = _pending[peer];
    if (state?.pending == null || !acceptPeer(peer)) {
      throw StateError('No safety code is awaiting verification.');
    }
    final cipher = state!.pending!.confirm(code);
    _sessions[peer] = cipher;
    _remove(peer);
    return cipher;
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
  _Exchange(this.id, this.initiated);
  final String id;
  final bool initiated;
  MeshHandshake? handshake;
  PendingMeshSession? pending;
  bool preparing = false;
  Timer? timer;
}
