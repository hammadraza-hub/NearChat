import 'dart:async';

import '../domain/chat.dart';
import 'bluetooth_mesh_router.dart';
import 'chat_transport.dart';
import 'frames.dart';
import 'pairings.dart';
import 'mesh_session_exchange.dart';

/// Connects authenticated endpoint sessions to the Bluetooth router.
class SecureMesh {
  SecureMesh({
    required Radio radio,
    required String localId,
    required bool Function(String peer) acceptPeer,
    required Pairings pairings,
    required void Function(String peer) onSession,
    required void Function(String link, Packet packet) onDirectPacket,
    required void Function(Peer peer) onFound,
    required void Function(String link) onLost,
    required void Function(String origin, Packet packet) onDeliver,
    required void Function(Object error) onError,
    (String, String)? Function(String peer)? routeFor,
    void Function(String peer)? onExpired,
    bool Function(String peer)? resuming,
  }) {
    exchange = MeshSessionExchange(
      localId: localId,
      sendKeyExchange: (peer, packet) => router.sendKeyExchange(peer, packet),
      acceptPeer: acceptPeer,
      pairings: pairings,
      onSession: onSession,
      onExpired: onExpired,
      resuming: resuming,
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
  Future<void> initiate(String peer, {String? invite}) =>
      exchange.initiate(peer, invite: invite);
  Future<void> send(String destination, Packet packet) =>
      router.send(destination, packet);

  Future<void> stop() async {
    exchange.clear();
    await router.stop();
  }
}
