import 'dart:async';

import '../domain/chat.dart';
import 'chat_transport.dart';
import 'frames.dart';
import 'mesh_cipher.dart';
import 'mesh_network.dart';

/// Connects encrypted mesh routing to a live Bluetooth radio.
///
/// Direct packets are exposed only to the caller's admission protocol. A
/// physical link must be explicitly approved before it can carry mesh traffic.
/// The caller is responsible for peer identity, consent, blocking and verified
/// end-to-end sessions. This class does not persist packets or create sessions.
class BluetoothMeshRouter {
  BluetoothMeshRouter({
    required this.radio,
    required String localId,
    required MeshCipher? Function(String peerId) sessionFor,
    required this.onDirectPacket,
    required this.onFound,
    required this.onLost,
    required MeshDeliver onDeliver,
    required this.onError,
    MeshDeliver? onKeyExchange,
    (String, String)? Function(String peer)? routeFor,
  }) {
    final transport = radio;
    network = MeshNetwork(
      localId: localId,
      approvedLinks: () => Set.unmodifiable(_approved),
      write: radio.send,
      guardedWrite: transport is BluetoothRadio
          ? transport.sendWhileLive
          : null,
      deliver: onDeliver,
      sessionFor: sessionFor,
      onKeyExchange: onKeyExchange,
      routeFor: routeFor,
    );
  }

  final Radio radio;
  final void Function(String link, Packet packet) onDirectPacket;
  final void Function(Peer peer) onFound;
  final void Function(String link) onLost;
  final void Function(Object error) onError;
  late final MeshNetwork network;
  final _live = <String>{};
  final _approved = <String>{};
  final _linkVersions = <String, int>{};
  int _allLinksVersion = 0;
  int _generation = 0;
  bool _started = false;

  Set<String> get liveLinks => Set.unmodifiable(_live);
  Set<String> get approvedLinks => Set.unmodifiable(_approved);

  Future<void> start() async {
    if (_started) throw StateError('Mesh radio is already active.');
    final transport = radio;
    if (transport is BluetoothRadio) {
      if (transport.paired) {
        throw StateError('Mesh requires Bluetooth LE, not paired mode.');
      }
      transport.meshMode = true;
    }
    final generation = ++_generation;
    _started = true;
    try {
      await radio.start(
        true,
        (link, packet) => _receive(generation, link, packet),
        (peer) {
          if (_started && generation == _generation) onFound(peer);
        },
        (link) => _lost(generation, link),
      );
      if (!_started || generation != _generation) {
        throw StateError('Mesh radio stopped while starting.');
      }
    } catch (_) {
      if (generation == _generation) await stop();
      rethrow;
    }
  }

  Future<void> join(String link) async {
    if (!_started || link.isEmpty) throw StateError('Mesh radio is not ready.');
    final generation = _generation;
    final linkVersion = _linkVersions[link] ?? 0;
    final allLinksVersion = _allLinksVersion;
    await radio.join(link);
    if (!_started ||
        generation != _generation ||
        (_linkVersions[link] ?? 0) != linkVersion ||
        _allLinksVersion != allLinksVersion) {
      throw StateError('Mesh radio disconnected while joining.');
    }
    _live.add(link);
  }

  /// Only call after the user has approved this directly connected peer.
  void approveLink(String link) {
    if (!_started || !_live.contains(link)) {
      throw StateError('Cannot approve a link that is not live.');
    }
    _approved.add(link);
  }

  void revokeLink(String link) {
    _approved.remove(link);
    network.linkDisconnected(link);
  }

  /// Admission messages are never forwarded by the mesh router.
  Future<void> sendDirect(String link, Packet packet) {
    if (!_started ||
        !_live.contains(link) ||
        packet['t'] == 'mesh' ||
        packet['t'] == 'meshKey') {
      throw StateError(
        'A live direct link and a non-mesh packet are required.',
      );
    }
    return radio.send(link, packet);
  }

  Future<void> send(String destination, Packet packet) {
    if (!_started) throw StateError('Mesh radio is not active.');
    return network.send(destination, packet);
  }

  Future<void> sendKeyExchange(String destination, Packet packet) {
    if (!_started) throw StateError('Mesh radio is not active.');
    return network.sendKeyExchange(destination, packet);
  }

  void _receive(int generation, String link, Packet packet) {
    if (!_started || generation != _generation || link.isEmpty) return;
    // An inbound GATT packet establishes that this physical link is live; it
    // does not grant permission to relay through it.
    _live.add(link);
    if (packet['t'] != 'mesh' && packet['t'] != 'meshKey') {
      onDirectPacket(link, packet);
      return;
    }
    if (!_approved.contains(link)) return;
    unawaited(
      network.receive(link, packet).catchError((Object error) {
        if (_started && generation == _generation) onError(error);
      }),
    );
  }

  void _lost(int generation, String link) {
    if (!_started || generation != _generation) return;
    if (link.isEmpty) {
      _allLinksVersion++;
      for (final existing in _live) {
        network.linkDisconnected(existing);
      }
      _live.clear();
      _approved.clear();
      network.clear();
    } else {
      _linkVersions[link] = (_linkVersions[link] ?? 0) + 1;
      _live.remove(link);
      revokeLink(link);
    }
    onLost(link);
  }

  Future<void> stop() async {
    _started = false;
    _generation++;
    _live.clear();
    _approved.clear();
    _linkVersions.clear();
    network.clear();
    await radio.stop();
  }
}
