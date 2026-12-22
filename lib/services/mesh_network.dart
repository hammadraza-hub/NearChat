import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../domain/chat.dart';
import 'frames.dart';
import 'mesh_cipher.dart';
import 'mesh_relay.dart';

typedef MeshWrite = Future<void> Function(String link, Packet packet);
typedef MeshDeliver = void Function(String origin, Packet packet);

/// Forwards packets only over currently approved links, without storing them.
/// Peer keys must be authenticated before being supplied to this layer.
class MeshNetwork {
  MeshNetwork({
    required this.localId,
    required this.approvedLinks,
    required this.write,
    required this.deliver,
    required this.sessionFor,
    this.onKeyExchange,
    this.routeFor,
    this.guardedWrite,
  }) : _relay = MeshRelay(localId),
       _keyRelay = MeshRelay(localId);

  final String localId;
  final Set<String> Function() approvedLinks;
  final MeshWrite write;
  final Future<void> Function(String link, Packet packet, bool Function() live)?
  guardedWrite;
  final MeshDeliver deliver;
  final MeshCipher? Function(String peerId) sessionFor;
  final MeshDeliver? onKeyExchange;
  // In live mode only send along the selected path. A path revision also
  // invalidates queued work when a more distant edge was replaced.
  final (String, String)? Function(String peer)? routeFor;
  Iterable<String> _linksTo(String destination, Set<String> links) {
    if (routeFor == null) return links;
    final route = routeFor!(destination);
    return route != null && links.contains(route.$1) ? [route.$1] : [];
  }

  final MeshRelay _relay;
  final MeshRelay _keyRelay;
  final _sending = <String, Future<void>>{};
  final _receiving = <String, Future<void>>{};
  final _linkWrites = <String, Future<void>>{};
  final _linkVersions = <String, int>{};
  int _generation = 0;

  static bool _validKeyOffer(Packet payload) {
    final phase = payload['phase'],
        exchange = payload['exchange'],
        key = payload['key'];
    final auth = payload['auth'];
    if (payload.length != 4 ||
        auth is! String ||
        auth.length != 44 ||
        (phase != 'offer' && phase != 'answer') ||
        exchange is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(exchange) ||
        key is! String ||
        key.length != 44) {
      return false;
    }
    try {
      return base64Decode(key).length == 32 && base64Decode(auth).length == 32;
    } on FormatException {
      return false;
    }
  }

  /// Only endpoints hold the credential needed to authenticate a key offer.
  Future<void> sendKeyExchange(String destination, Packet payload) async {
    if (destination.isEmpty ||
        destination == localId ||
        !_validKeyOffer(payload)) {
      throw const FormatException('Invalid key exchange.');
    }
    final links = {
      for (final link in _linksTo(destination, approvedLinks()))
        link: _linkVersions[link] ?? 0,
    };
    final route = routeFor?.call(destination);
    if (links.isEmpty) throw StateError('No connected route.');
    await _broadcast(
      links,
      {
        't': 'meshKey',
        'id': freshId(),
        'from': localId,
        'to': destination,
        'hops': MeshRelay.maxHops,
        'payload': Map<String, dynamic>.of(payload),
      },
      _generation,
      incomingIsLive: () => route == routeFor?.call(destination),
    );
  }

  Future<void> send(String destination, Packet packet) {
    final generation = _generation;
    final route = routeFor?.call(destination);
    final session = sessionFor(destination);
    if (session == null) {
      return Future.error(StateError('No verified encryption session.'));
    }
    final links = {
      for (final link in _linksTo(destination, approvedLinks()))
        link: _linkVersions[link] ?? 0,
    };
    final task = (_sending[destination] ?? Future<void>.value()).then(
      (_) => _send(
        destination,
        packet,
        generation,
        links,
        session,
        () =>
            routeFor == null ||
            (route == routeFor!(destination) &&
                identical(sessionFor(destination), session)),
      ),
    );
    _sending[destination] = task.catchError((Object _) {});
    return task;
  }

  Future<void> _send(
    String destination,
    Packet packet,
    int generation,
    Map<String, int> links,
    MeshCipher session,
    bool Function() stillCurrent,
  ) async {
    if (destination.isEmpty || destination == localId) {
      throw ArgumentError('A different destination is required.');
    }
    if (links.isEmpty) throw StateError('No connected route.');
    if (!stillCurrent() || generation != _generation) {
      throw StateError('Disconnected.');
    }
    final payload = Map<String, dynamic>.of(packet);
    final data = payload['data'];
    if (payload['t'] == 'chunk' && data is Uint8List) {
      payload['data'] = base64Encode(data);
    }
    final envelope = <String, dynamic>{
      't': 'mesh',
      'id': freshId(),
      'from': localId,
      'to': destination,
      'hops': MeshRelay.maxHops,
      'payload': await session.seal(localId, destination, payload),
    };
    if (generation != _generation) throw StateError('Disconnected.');
    await _broadcast(links, envelope, generation, incomingIsLive: stillCurrent);
  }

  Future<void> receive(String incomingLink, Packet packet) async {
    final destination = packet['to'], source = packet['from'];
    if (destination is! String || source is! String || packet.length != 6) {
      return;
    }
    final route = routeFor?.call(destination);
    final back = routeFor?.call(source);
    if (routeFor != null &&
        (back == null || (destination != localId && route == null))) {
      return;
    }
    final generation = _generation;
    final incomingVersion = _linkVersions[incomingLink] ?? 0;
    bool incomingIsLive() =>
        generation == _generation &&
        routeFor?.call(destination) == route &&
        routeFor?.call(source) == back &&
        (_linkVersions[incomingLink] ?? 0) == incomingVersion &&
        approvedLinks().contains(incomingLink);
    final payload = packet['payload'];
    if (packet['t'] == 'meshKey') {
      if (payload is! Map<String, dynamic> || !_validKeyOffer(payload)) return;
      final decision = _keyRelay.receive(
        fromLink: incomingLink,
        approvedLinks: approvedLinks().toSet(),
        packet: {...packet, 't': 'mesh'},
      );
      if (decision.delivery case final delivery?) {
        if (incomingIsLive()) {
          onKeyExchange?.call(delivery['from'] as String, Map.of(payload));
        }
      }
      if (decision.forward case final forward?) {
        await _broadcast(
          {
            for (final link in _linksTo(destination, decision.links))
              link: _linkVersions[link] ?? 0,
          },
          {
            't': 'meshKey',
            'id': forward['id'],
            'from': forward['from'],
            'to': forward['to'],
            'hops': forward['hops'],
            'payload': payload,
          },
          generation,
          incomingIsLive: incomingIsLive,
        );
      }
      return;
    }
    if (packet['t'] != 'mesh' ||
        payload is! Map<String, dynamic> ||
        payload.length != 4 ||
        payload['t'] != 'sealed' ||
        payload['nonce'] is! String ||
        (payload['nonce'] as String).length != 16 ||
        payload['mac'] is! String ||
        (payload['mac'] as String).length != 24 ||
        payload['body'] is! String ||
        (payload['body'] as String).length > 6668) {
      return;
    }
    final decision = _relay.receive(
      fromLink: incomingLink,
      approvedLinks: approvedLinks().toSet(),
      packet: packet,
    );
    if (decision.delivery case final delivery?) {
      final origin = delivery['from'] as String;
      final session = sessionFor(origin);
      if (session == null) return;
      final task = (_receiving[origin] ?? Future<void>.value()).then((_) async {
        if (!incomingIsLive()) throw StateError('Disconnected.');
        final decoded = await session.open(
          origin,
          localId,
          Map<String, dynamic>.of(delivery['payload'] as Map<String, dynamic>),
        );
        if (!incomingIsLive()) throw StateError('Disconnected.');
        if (routeFor == null || identical(session, sessionFor(origin))) {
          deliver(origin, decoded);
        }
      });
      _receiving[origin] = task.catchError((Object _) {});
      await task;
    }
    if (decision.forward case final forward?) {
      await _broadcast(
        {
          for (final link in _linksTo(destination, decision.links))
            link: _linkVersions[link] ?? 0,
        },
        forward,
        generation,
        incomingIsLive: incomingIsLive,
      );
    }
  }

  Future<void> _broadcast(
    Map<String, int> links,
    Packet packet,
    int generation, {
    bool Function()? incomingIsLive,
  }) async {
    final outcomes = await Future.wait([
      for (final link in links.keys)
        () async {
          try {
            await _writeLink(
              link,
              packet,
              generation,
              links[link]!,
              incomingIsLive,
            );
            return true;
          } catch (_) {
            return false;
          }
        }(),
    ]);
    if (!outcomes.contains(true)) throw StateError('No connected route.');
  }

  Future<void> _writeLink(
    String link,
    Packet packet,
    int generation,
    int linkVersion,
    bool Function()? incomingIsLive,
  ) {
    final task = (_linkWrites[link] ?? Future<void>.value()).then((_) {
      bool live() =>
          generation == _generation &&
          (_linkVersions[link] ?? 0) == linkVersion &&
          approvedLinks().contains(link) &&
          (incomingIsLive == null || incomingIsLive());
      if (!live()) {
        throw StateError('Disconnected.');
      }
      return guardedWrite?.call(link, packet, live) ?? write(link, packet);
    });
    _linkWrites[link] = task.catchError((Object _) {});
    return task;
  }

  /// Invalidates queued sends from the old incarnation of a physical link.
  void linkDisconnected(String link) {
    _linkVersions[link] = (_linkVersions[link] ?? 0) + 1;
  }

  void clear() {
    _generation++;
    _relay.clear();
    _keyRelay.clear();
    _sending.clear();
    _receiving.clear();
    _linkWrites.clear();
    _linkVersions.clear();
  }
}
