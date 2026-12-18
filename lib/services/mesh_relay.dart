/// In-memory forwarding decisions for connected mesh peers.
///
/// The caller must only supply approved links and must not persist transit
/// payloads. This class does not authenticate the origin or encrypt payloads.
class MeshRelay {
  MeshRelay(this.localId, {this.maxSeen = 512}) {
    if (localId.isEmpty || maxSeen < 1) {
      throw ArgumentError('A local ID and a positive cache size are required.');
    }
  }

  static const maxHops = 6;
  final String localId;
  final int maxSeen;
  // Remember the largest remaining hop count. A shorter path may arrive after
  // a longer one, and needs to be forwarded farther even if the ID was seen.
  final _seen = <String, int>{};

  /// Returns one delivery or a set of live links to forward to. Replayed,
  /// malformed, expired, or unapproved packets do not get forwarded.
  MeshDecision receive({
    required String fromLink,
    required Set<String> approvedLinks,
    required Map<String, dynamic> packet,
  }) {
    if (!approvedLinks.contains(fromLink) || packet['t'] != 'mesh') {
      return const MeshDecision();
    }
    final id = packet['id'], origin = packet['from'], target = packet['to'];
    final hops = packet['hops'], payload = packet['payload'];
    if (id is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
        origin is! String ||
        origin.isEmpty ||
        origin.length > 128 ||
        target is! String ||
        target.isEmpty ||
        target.length > 128 ||
        hops is! int ||
        hops < 0 ||
        hops > maxHops ||
        payload is! Map<String, dynamic>) {
      return const MeshDecision();
    }
    if (origin == localId) return const MeshDecision();
    final key = '$origin:$id';
    final previousHops = _seen[key];
    if (previousHops != null && (target == localId || hops <= previousHops)) {
      return const MeshDecision();
    }
    _seen[key] = hops;
    while (_seen.length > maxSeen) {
      _seen.remove(_seen.keys.first);
    }
    if (target == localId) return MeshDecision(delivery: packet);
    if (hops == 0) return const MeshDecision();
    final destinations = approvedLinks.difference({fromLink});
    if (destinations.isEmpty) return const MeshDecision();
    return MeshDecision(
      links: destinations,
      forward: {...packet, 'hops': hops - 1},
    );
  }

  void clear() => _seen.clear();
}

class MeshDecision {
  const MeshDecision({this.delivery, this.forward, this.links = const {}});
  final Map<String, dynamic>? delivery, forward;
  final Set<String> links;
}
