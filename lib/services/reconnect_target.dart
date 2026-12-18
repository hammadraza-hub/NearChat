import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/chat.dart';

class ReconnectTarget {
  const ReconnectTarget({
    required this.peer,
    required this.key,
    required this.host,
    required this.paired,
    required this.link,
  });

  final Peer peer;
  final String key;
  final bool host;
  final bool paired;
  final String link;

  String encode() => jsonEncode({
    'id': peer.id,
    'name': peer.name,
    'key': key,
    'host': host,
    'paired': paired,
    'link': link,
  });

  static ReconnectTarget? decode(String? data) {
    if (data == null) return null;
    try {
      final value = jsonDecode(data);
      final String id = value['id'];
      final String name = value['name'];
      final String key = value['key'];
      final bool host = value['host'];
      final bool paired = value['paired'];
      final String link = value['link'];
      if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(key) ||
          name.trim().isEmpty ||
          (!host && link.isEmpty)) {
        return null;
      }
      return ReconnectTarget(
        peer: Peer(id, name),
        key: key,
        host: host,
        paired: paired,
        link: link,
      );
    } catch (_) {
      return null;
    }
  }
}

String reconnectProof(
  String key,
  String role,
  String host,
  String guest,
  String clientNonce,
  String hostNonce,
) {
  final bytes = [
    for (var i = 0; i < key.length; i += 2)
      int.parse(key.substring(i, i + 2), radix: 16),
  ];
  final message = utf8.encode('$role:$host:$guest:$clientNonce:$hostNonce');
  return Hmac(sha256, bytes).convert(message).toString();
}

bool matchesProof(String expected, Object? received) {
  if (received is! String || received.length != expected.length) return false;
  var diff = 0;
  for (var i = 0; i < expected.length; i++) {
    diff |= expected.codeUnitAt(i) ^ received.codeUnitAt(i);
  }
  return diff == 0;
}
