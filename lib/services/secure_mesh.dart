import 'dart:async';

import '../domain/chat.dart';
import 'bluetooth_mesh_router.dart';
import 'chat_transport.dart';
import 'frames.dart';
import 'mesh_cipher.dart';
import 'mesh_handshake.dart';
import 'mesh_session_exchange.dart';

/// Experimental connection between the radio, key exchange and mesh router.
/// Callers must obtain direct-link approval and compare safety codes with the
/// intended person before using the resulting sessions.
class SecureMesh {
  SecureMesh({
    required Radio radio,
    required String localId,
    required bool Function(String peer) acceptPeer,
    required void Function(String peer, PendingMeshSession pending)
    onSafetyCode,
    required void Function(String link, Packet packet) onDirectPacket,
    required void Function(Peer peer) onFound,
    required void Function(String link) onLost,
    required void Function(String origin, Packet packet) onDeliver,
    required void Function(Object error) onError,
    (String, String)? Function(String peer)? routeFor,
    void Function(String peer)? onExpired,
  }) {
    exchange = MeshSessionExchange(
      localId: localId,
      sendKeyExchange: (peer, packet) => router.sendKeyExchange(peer, packet),
      acceptPeer: acceptPeer,
      onSafetyCode: onSafetyCode,
      onExpired: onExpired,
    );
    router = BluetoothMeshRouter(
      radio: radio,
      localId: localId,
      sessionFor: exchange.sessionFor,
      routeFor: routeFor,
      onDirectPacket: onDirectPacket,
      onFound: onFound,
      onLost: (link) {
        // With a route table the caller invalidates only affected paths.
        if (link.isEmpty || routeFor == null) {
          exchange.clear();
          router.network.clear();
        }
        onLost(link);
      },
      onDeliver: onDeliver,
      onError: onError,
      onKeyExchange: (peer, packet) {
        unawaited(exchange.receive(peer, packet).catchError(onError));
      },
    );
  }

  late final BluetoothMeshRouter router;
  late final MeshSessionExchange exchange;

  Future<void> start() => router.start();
  Future<void> join(String link) => router.join(link);
  void approveLink(String link) => router.approveLink(link);
  Future<void> initiate(String peer) => exchange.initiate(peer);
  MeshCipher confirm(String peer, String code) => exchange.confirm(peer, code);
  Future<void> send(String destination, Packet packet) =>
      router.send(destination, packet);

  Future<void> stop() async {
    exchange.clear();
    await router.stop();
  }
}
