import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// An invitation lives only while its QR is on screen. Never advertise it.
class ChatInvite {
  ChatInvite({this.onlyPeer}) {
    final random = Random.secure();
    token = base64UrlEncode(List.generate(32, (_) => random.nextInt(256)));
  }
  final String? onlyPeer;
  String? claimedBy;
  late final String token;
  final _age = Stopwatch()..start();
  static const lifetime = Duration(minutes: 2);
  bool get expired => _age.elapsed >= lifetime;

  static bool valid(String value) =>
      RegExp(r'^[A-Za-z0-9_-]{43}=$').hasMatch(value) &&
      base64UrlEncode(base64Url.decode(value)) == value;
}

/// Only the derived, per-contact reconnect key is saved. The QR and live
/// message keys are never persisted. Scope records to this installation.
class Pairings {
  Pairings(this.localId);
  final String localId;
  static const _storage = FlutterSecureStorage();
  String get _prefix => 'nearchat.pair.v2.$localId.';
  final _keys = <String, String>{};
  bool locked = false;
  ChatInvite? invitation;
  String? saved(String peer) => _keys[peer];

  Future<void> load() async {
    final records = await _storage.readAll();
    for (final entry in records.entries) {
      if (!entry.key.startsWith(_prefix)) continue;
      final id = entry.key.substring(_prefix.length);
      if (RegExp(r'^[0-9a-f]{32}$').hasMatch(id) &&
          ChatInvite.valid(entry.value)) {
        _keys[id] = entry.value;
      }
    }
  }

  String? incoming(String peer) {
    if (locked) return null;
    final savedKey = saved(peer);
    if (savedKey != null) return savedKey;
    final invite = invitation;
    if (invite == null ||
        invite.expired ||
        (invite.onlyPeer != null && invite.onlyPeer != peer)) {
      return null;
    }
    return invite.token;
  }

  Future<void> remember(String peer, String key) async {
    if (_keys.containsKey(peer)) return;
    _keys[peer] = key;
    await _storage.write(key: '$_prefix$peer', value: key);
  }
}
