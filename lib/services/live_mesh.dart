import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';

import '../domain/chat.dart';
import 'chat_transport.dart';
import 'frames.dart';
import 'pairings.dart';
import 'mesh_relay.dart';
import 'secure_mesh.dart';
import 'range_policy.dart';

final _id = RegExp(r'^[0-9a-f]{32}$');

class MeshPath {
  MeshPath(this.peer, this.link, this.hops, this.revision, {double? cost})
    : cost = cost ?? hops.length.toDouble();
  final Peer peer;
  final String link, revision;
  final List<String> hops;
  final double cost;
}

class _Neighbour {
  _Neighbour(this.peer, this.token);
  final Peer peer;
  final String token;
  bool local = false, remote = false;
  DateTime lastSeen = DateTime.now();
  List<MeshPath> routes = [];
  int writeMs = 0;
  bool get approved => local && remote;
}

/// A user-approved BLE graph. Route advertisements contain only public
/// discovery information. Never use advertised names as proof of identity.
class LiveMesh {
  LiveMesh({
    required this.radio,
    required this.me,
    required this.pairings,
    required this.blocked,
    required this.changed,
    required this.problem,
    required this.found,
    required this.onOffline,
    required this.onVerified,
    required this.deliver,
    required this.onRadioOff,
  }) {
    secure = SecureMesh(
      radio: radio,
      localId: me.id,
      acceptPeer: _known,
      pairings: pairings,
      routeFor: (id) {
        final route = paths[id];
        if (route == null || !_known(id)) return null;
        return (route.link, route.revision);
      },
      onFound: _discovered,
      onDirectPacket: _direct,
      onLost: (link) {
        if (link.isEmpty) {
          onRadioOff();
        } else {
          _remove(link);
        }
      },
      resuming: _waiting.containsKey,
      onSession: (peer) {
        _awaitConfirmation(peer);
        changed();
      },
      onExpired: (peer) {
        if (_known(peer)) changed();
      },
      onDeliver: _receive,
      onError: (_) {
        if (_running) {
          problem(
            'A mesh packet could not be processed. Check the Bluetooth link.',
          );
        }
      },
    );
  }

  final Radio radio;
  final _candidates = <String>[];
  final _random = Random();
  Timer? _dialTimer;
  final _suspended = <String>{};
  final _retryAt = <String, DateTime>{};
  final _failures = <String, int>{};
  final _routeChanged = <String, DateTime>{};
  Timer? _confirmationRetry;
  String? _preferredPeer, _preferredHint;
  void preferPeer(String id, {String? hint}) {
    if (blocked(id) || id == me.id) return;
    _preferredPeer = id;
    _preferredHint = hint;
    _dialTimer?.cancel();
    _dialTimer = null;
    _scheduleDial();
  }

  void clearPreferredPeer(String id) {
    if (_preferredPeer == id) {
      _preferredPeer = _preferredHint = null;
    }
  }

  void _discovered(Peer peer) {
    found(peer);
    if (_candidates.contains(peer.id)) {
      _scheduleDial();
      return;
    }
    if (_candidates.length == 64) {
      final old = _candidates.removeAt(0);
      _retryAt.remove(old);
      _failures.remove(old);
    }
    _candidates.add(peer.id);
    _scheduleDial();
  }

  void _scheduleDial() {
    if (!_running ||
        _timer == null ||
        outgoing != null ||
        _dialTimer != null ||
        _candidates.isEmpty) {
      return;
    }
    final available = _candidates
        .where(
          (id) =>
              !_neighbours.containsKey(id) &&
              !(id.startsWith('out:') &&
                  _neighbours.containsKey('in:${id.substring(4)}')),
        )
        .toList();
    if (available.isEmpty) return;
    final now = DateTime.now();
    final earliest = available
        .map((id) => _retryAt[id] ?? now)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final wait = earliest.isAfter(now)
        ? earliest.difference(now)
        : Duration.zero;
    _dialTimer = Timer(
      wait + Duration(milliseconds: 150 + _random.nextInt(600)),
      () {
        _dialTimer = null;
        if (!_running || outgoing != null) return;
        final candidates = _candidates.toList();
        if (_preferredHint != null && radio is PeerHintSource) {
          // A public advertisement is only a scheduling hint, never approval.
          final preferred = candidates
              .where(
                (id) => (radio as PeerHintSource).hintFor(id) == _preferredHint,
              )
              .toSet();
          candidates.sort(
            (a, b) =>
                (preferred.contains(b) ? 1 : 0) -
                (preferred.contains(a) ? 1 : 0),
          );
        }
        for (final id in candidates) {
          if ((_retryAt[id]?.isAfter(DateTime.now()) ?? false) ||
              _neighbours.containsKey(id) ||
              (id.startsWith('out:') &&
                  _neighbours.containsKey('in:${id.substring(4)}'))) {
            continue;
          }
          _candidates.remove(id);
          _candidates.add(id);
          unawaited(join(id));
          break;
        }
        _scheduleDial();
      },
    );
  }

  final Peer me;
  final bool Function(String id) blocked;
  final VoidCallback changed, onRadioOff;
  final void Function(Peer peer) found, onVerified;
  final void Function(String message) problem;
  final void Function(String id) onOffline;
  final void Function(String id, Packet packet) deliver;
  late final SecureMesh secure;
  final _neighbours = <String, _Neighbour>{};
  final paths = <String, MeshPath>{};
  final Pairings pairings;
  final _verified = <String>{};
  final _waiting = <String, DateTime>{};
  final _sendingRoutes = <String>{}, _dirty = <String>{};
  Timer? _timer, _joinTimeout;
  bool _running = false;
  String? outgoing, _nonce;
  bool get waitingForApproval =>
      (outgoing != null && !_neighbours.containsKey(outgoing)) ||
      _neighbours.values.any((n) => n.local && !n.remote);
  Map<String, Peer> get requests => {
    for (final e in _neighbours.entries)
      if (!e.value.local) e.key: e.value.peer,
  };
  bool _known(String id) => _running && paths.containsKey(id) && !blocked(id);
  bool verified(String id) => _known(id) && _verified.contains(id);
  bool verifying(String id) =>
      _waiting.containsKey(id) || secure.exchange.waiting(id);
  bool hasPeer(String id) =>
      paths.containsKey(id) ||
      _suspended.contains(id) ||
      _neighbours.values.any((n) => n.peer.id == id);

  Future<void> start() async {
    _running = true;
    await secure.start();
    if (_running) {
      _timer = Timer.periodic(const Duration(seconds: 12), (_) => _tick());
      _scheduleDial();
    }
  }

  Future<void> join(String link) async {
    if (!_running || outgoing != null) return;
    outgoing = link;
    final token = _nonce = freshId();
    changed();
    try {
      await secure.join(link);
      if (!_running || _nonce != token) return;
      _joinTimeout = Timer(const Duration(seconds: 20), () {
        if (_nonce == token) {
          _reject(link);
        }
      });
      await secure.router.sendDirect(link, {
        't': 'hello',
        'who': me.toJson(),
        'token': token,
      });
    } catch (_) {
      if (_running && _nonce == token) {
        _remove(link);
      }
    }
  }

  void _sendDirect(String link, Packet data) {
    if (!_running || !secure.router.liveLinks.contains(link)) return;
    final neighbour = _neighbours[link];
    unawaited(
      secure.router.sendDirect(link, data).catchError((Object _) {
        if (_running && identical(neighbour, _neighbours[link])) _remove(link);
      }),
    );
  }

  Peer? _parse(Object? raw) {
    if (raw is! Map || raw['id'] is! String || raw['name'] is! String) {
      return null;
    }
    final p = Peer.from(raw);
    if (!_id.hasMatch(p.id) ||
        p.id == me.id ||
        blocked(p.id) ||
        p.name.trim().isEmpty ||
        p.name.length > 100 ||
        p.name.characters.length > 40) {
      return null;
    }
    return p;
  }

  void _direct(String link, Packet packet) {
    if (!_running) return;
    final kind = packet['t'], token = packet['token'];
    if (token is! String || !_id.hasMatch(token)) return;
    final existing = _neighbours[link];
    if (kind == 'bye' &&
        (existing?.token == token || (link == outgoing && token == _nonce))) {
      _remove(link);
      return;
    }
    if (kind == 'hello' || kind == 'welcome') {
      if (existing != null ||
          (kind == 'hello' && link == outgoing) ||
          (kind == 'welcome' && (outgoing != link || token != _nonce))) {
        return;
      }
      final peer = _parse(packet['who']);
      if (peer == null ||
          _neighbours.length >= 10 ||
          _neighbours.values.any((n) => n.peer.id == peer.id)) {
        _sendDirect(link, {'t': 'bye', 'token': token});
        _remove(link);
        return;
      }
      _neighbours[link] = _Neighbour(peer, token);
      if (kind == 'hello') {
        _sendDirect(link, {'t': 'welcome', 'token': token, 'who': me.toJson()});
      }
      answer(link, true);
      changed();
      return;
    }
    if (existing == null ||
        token != existing.token ||
        blocked(existing.peer.id)) {
      return;
    }
    if (kind == 'permit' && !existing.remote) {
      existing.remote = true;
      _approved(link, existing);
    } else if (kind == 'routes' && existing.approved) {
      _learn(link, existing, packet['routes']);
    }
  }

  void answer(String link, bool allow) {
    final n = _neighbours[link];
    if (n == null || n.local) return;
    if (!allow || blocked(n.peer.id)) {
      _reject(link);
      return;
    }
    n.local = true;
    _sendDirect(link, {'t': 'permit', 'token': n.token});
    _approved(link, n);
  }

  void _approved(String link, _Neighbour n) {
    if (n.approved) {
      _retryAt.remove(link);
      _failures.remove(link);
      if (outgoing == link) _joinTimeout?.cancel();
      secure.approveLink(link);
      n.lastSeen = DateTime.now();
      _rebuild(newLink: true);
    }
    changed();
  }

  void _reject(String link) {
    final token = _neighbours[link]?.token ?? _nonce;
    _sendDirect(link, {'t': 'bye', 'token': token});
    _remove(link);
  }

  void _remove(String link) {
    if (!_running) return;
    if (outgoing == link) {
      final failures = _failures[link] ?? 0;
      _retryAt[link] = DateTime.now().add(retryDelay(failures));
      _failures[link] = (failures + 1).clamp(0, 4);
      _joinTimeout?.cancel();
      outgoing = _nonce = null;
      if (radio case final BluetoothRadio transport) {
        unawaited(transport.leave(link));
      }
    }
    secure.router.revokeLink(link);
    if (_neighbours.remove(link) != null) {
      _rebuild();
    }
    _scheduleDial();
    changed();
  }

  void _learn(String link, _Neighbour n, Object? rows) {
    if (rows is! List || rows.length > 10) return;
    final routes = <MeshPath>[];
    for (final row in rows) {
      if (row is! Map) continue;
      final peer = _parse(row['peer']),
          path = row['path'],
          revision = row['revision'];
      if (peer == null ||
          path is! List ||
          path.isEmpty ||
          path.length > MeshRelay.maxHops ||
          path.last != peer.id ||
          path.contains(me.id) ||
          path.contains(n.peer.id) ||
          path.toSet().length != path.length ||
          revision is! String ||
          !_id.hasMatch(revision) ||
          path.any((v) => v is! String || !_id.hasMatch(v) || blocked(v))) {
        continue;
      }
      final tag = sha256
          .convert(utf8.encode(n.token + revision))
          .toString()
          .substring(0, 32);
      routes.add(
        MeshPath(
          peer,
          link,
          [n.peer.id, ...path.cast<String>()],
          tag,
          cost: row['cost'] is num && (row['cost'] as num).isFinite
              ? (row['cost'] as num).toDouble().clamp(
                  path.length.toDouble(),
                  100.0,
                )
              : path.length.toDouble(),
        ),
      );
    }
    n.lastSeen = DateTime.now();
    n.routes = routes;
    _rebuild();
  }

  void _rebuild({bool newLink = false}) {
    final now = DateTime.now();
    final next = <String, MeshPath>{};
    final options = <String, List<MeshPath>>{};
    void add(MeshPath route) {
      if (route.hops.length > MeshRelay.maxHops) return;
      options.putIfAbsent(route.peer.id, () => []).add(route);
    }

    for (final e in _neighbours.entries) {
      final n = e.value;
      if (!n.approved) continue;
      final cost = linkCost(
        rssi: radio is LinkSignalSource
            ? (radio as LinkSignalSource).signalFor(e.key)
            : null,
        silent: now.difference(n.lastSeen),
        writeMs: n.writeMs,
      );
      add(MeshPath(n.peer, e.key, [n.peer.id], n.token, cost: cost));
      for (final route in n.routes) {
        add(
          MeshPath(
            route.peer,
            route.link,
            route.hops,
            route.revision,
            cost: cost + route.cost,
          ),
        );
      }
    }
    // Keep directly attached neighbours represented when the advertised peer
    // budget is full, so a large remote list cannot hide a local relay.
    final order = <String>{
      for (final n in _neighbours.values.where((n) => n.approved)) n.peer.id,
      ...options.keys,
    };
    for (final id in order) {
      if (next.length >= 10) break;
      final choices = options[id]!
        ..sort((a, b) {
          final order = a.cost.compareTo(b.cost);
          return order != 0 ? order : a.hops.length.compareTo(b.hops.length);
        });
      final best = choices.first;
      final old = paths[id];
      final current = choices
          .where((r) => r.link == old?.link && r.revision == old?.revision)
          .firstOrNull;
      next[id] =
          !newLink &&
              current != null &&
              retainRoute(
                currentCost: current.cost,
                bestCost: best.cost,
                age: now.difference(_routeChanged[id] ?? now),
                currentHealthy:
                    now
                        .difference(_neighbours[current.link]!.lastSeen)
                        .inSeconds <
                    36,
              )
          ? current
          : best;
    }
    bool same(String id) =>
        next[id]?.link == paths[id]?.link &&
        next[id]?.revision == paths[id]?.revision &&
        next[id]?.peer.name == paths[id]?.peer.name;
    if (next.length == paths.length && next.keys.every(same)) {
      final metricChanged = next.keys.any(
        (id) => (next[id]!.cost - paths[id]!.cost).abs() >= 0.5,
      );
      paths
        ..clear()
        ..addAll(next);
      // A fast peer can advertise while our permit is still being sent.
      // Announce the routes once this link can carry our reply.
      if (newLink || metricChanged) _publish();
      return;
    }
    for (final id in paths.keys.where((id) => !same(id)).toList()) {
      if (_verified.remove(id) || _waiting.containsKey(id)) {
        _waiting.remove(id);
        if (_suspended.length >= 64) _forget(_suspended.first);
        _suspended.add(id);
        onOffline(id);
      } else {
        _forget(id);
      }
    }
    for (final id in next.keys.where((id) => !same(id))) {
      _routeChanged[id] = now;
    }
    _routeChanged.removeWhere((id, _) => !next.containsKey(id));
    paths
      ..clear()
      ..addAll(next);
    for (final id in next.keys.where(_suspended.contains).toList()) {
      _suspended.remove(id);
      _awaitConfirmation(id);
    }
    _scheduleDial();
    _publish();
    _reconnectSaved();
    changed();
  }

  void _publish() {
    for (final link in secure.router.approvedLinks) {
      if (!_sendingRoutes.add(link)) {
        _dirty.add(link);
        continue;
      }
      unawaited(_advertise(link));
    }
  }

  Future<void> _advertise(String link) async {
    try {
      do {
        _dirty.remove(link);
        final n = _neighbours[link];
        if (!_running || n == null || !n.approved) return;
        final routes = [
          for (final route in paths.values)
            if (route.hops.length <= MeshRelay.maxHops &&
                !route.hops.contains(n.peer.id))
              {
                'peer': route.peer.toJson(),
                'path': route.hops,
                'revision': route.revision,
                'cost': route.cost,
              },
        ];
        final watch = Stopwatch()..start();
        await secure.router.sendDirect(link, {
          't': 'routes',
          'token': n.token,
          'routes': routes,
        });
        n.writeMs = ((n.writeMs * 3 + watch.elapsedMilliseconds) / 4).round();
      } while (_dirty.contains(link));
    } catch (_) {
      _remove(link);
    } finally {
      _sendingRoutes.remove(link);
    }
  }

  void _tick() {
    final now = DateTime.now();
    _scheduleDial();
    for (final e in _neighbours.entries.toList()) {
      if (now.difference(e.value.lastSeen).inSeconds > 60) _reject(e.key);
    }
    _rebuild();
    _publish();
    for (final e in _waiting.entries.toList()) {
      if (now.difference(e.value).inSeconds >= 12) {
        _forget(e.key);
      }
    }
    _reconnectSaved();
  }

  void _reconnectSaved() {
    for (final id in paths.keys.toList()) {
      if (pairings.saved(id) != null &&
          !verified(id) &&
          !verifying(id) &&
          _known(id) &&
          secure.exchange.hasCapacity) {
        unawaited(connect(id));
      }
    }
  }

  /// A manual retry should not stop the radio or break another chat's route.
  Future<void> retrySavedPeer(String id, {String? lastLink}) async {
    if (!_running ||
        blocked(id) ||
        pairings.saved(id) == null ||
        verified(id)) {
      return;
    }
    if (_known(id)) {
      if (_waiting.containsKey(id)) {
        _signal(id, 'ready');
      } else if (!verifying(id)) {
        await connect(id);
      }
      return;
    }
    // Try the last first hop (possibly a relay) before other advertisers.
    // The address may have changed, so keep ordinary discovery running.
    final candidate = lastLink?.replaceFirst(RegExp(r'^in:'), 'out:');
    if (candidate != null && _candidates.remove(candidate)) {
      _candidates.insert(0, candidate);
      _retryAt.remove(candidate);
    }
    _dialTimer?.cancel();
    _dialTimer = null;
    _scheduleDial();
    _publish();
  }

  Future<void> connect(String peer, {String? invite}) async {
    if (!_known(peer) || verified(peer) || verifying(peer)) return;
    try {
      final request = secure.initiate(peer, invite: invite);
      changed();
      await request;
    } catch (_) {
      if (_running && invite != null) {
        problem('Could not start chat. Scan a fresh QR.');
      }
    }
  }

  void _awaitConfirmation(String peer) {
    _waiting[peer] = DateTime.now();
    _signal(peer, 'ready');
    _confirmationRetry ??= Timer.periodic(const Duration(seconds: 2), (timer) {
      if (!_running || _waiting.isEmpty) {
        timer.cancel();
        _confirmationRetry = null;
        return;
      }
      for (final id in _waiting.keys.toList()) {
        if (_known(id)) _signal(id, 'ready');
      }
    });
  }

  void _signal(String peer, String kind) {
    unawaited(
      secure.send(peer, {'t': kind}).catchError((Object _) {
        if (_known(peer)) problem('Unable to confirm this mesh connection.');
      }),
    );
  }

  void _receive(String peer, Packet packet) {
    if (!_known(peer)) return;
    final kind = packet['t'];
    if (kind == 'ready' || kind == 'readyAck') {
      if (!_waiting.containsKey(peer) && !verified(peer)) return;
      if (kind == 'ready') _signal(peer, 'readyAck');
      _waiting.remove(peer);
      if (_verified.add(peer)) {
        unawaited(
          secure.exchange.remember(peer).catchError((Object _) {
            if (_running) {
              problem(
                'Chat connected, but the reconnect key could not be saved.',
              );
            }
          }),
        );
        onVerified(paths[peer]!.peer);
        changed();
      }
    } else if (verified(peer)) {
      deliver(peer, packet);
    }
  }

  Future<void> send(String peer, Packet packet) async {
    if (!verified(peer)) throw StateError('Connect to the recipient first.');
    await secure.send(peer, packet);
  }

  void _forget(String id) {
    _suspended.remove(id);
    _waiting.remove(id);
    _verified.remove(id);
    secure.exchange.forget(id);
    onOffline(id);
  }

  Future<void> stop() async {
    _running = false;
    _dialTimer?.cancel();
    _confirmationRetry?.cancel();
    _timer?.cancel();
    _joinTimeout?.cancel();
    final links = secure.router.liveLinks;
    final leaves = [
      for (final e in _neighbours.entries)
        if (links.contains(e.key))
          secure.router
              .sendDirect(e.key, {'t': 'bye', 'token': e.value.token})
              .catchError((Object _) {}),
    ];
    secure.exchange.clear();
    secure.router.network.clear();
    paths.clear();
    _verified.clear();
    _waiting.clear();
    await Future.wait(
      leaves,
    ).timeout(const Duration(seconds: 1), onTimeout: () => []);
    await secure.stop();
  }
}
