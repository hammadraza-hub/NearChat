import 'package:flutter/widgets.dart';
import '../domain/chat.dart';

import 'pairings.dart';

/// Version 2 is a private, single-use invitation. Version 1 locates saved peers only.
class ContactQr {
  ContactQr({required this.id, required this.name, this.hint, this.invite}) {
    if ((invite != null && !ChatInvite.valid(invite!)) ||
        !_id.hasMatch(id) ||
        name.trim().isEmpty ||
        name.length > 100 ||
        name.characters.length > 40 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name) ||
        (hint != null && !_hint.hasMatch(hint!))) {
      throw const FormatException('Invalid NearChat contact code.');
    }
  }
  final String id, name;
  final String? hint, invite;
  static final _id = RegExp(r'^[0-9a-f]{32}$');
  static final _hint = RegExp(r'^[0-9a-f]{16}$');
  Peer get peer => Peer(id, name);
  String encode() => Uri(
    scheme: 'nearchat',
    host: 'contact',
    queryParameters: {
      'v': invite == null ? '1' : '2',
      'invite': ?invite,
      'id': id,
      'name': name,
      'hint': ?hint,
    },
  ).toString();

  static ContactQr parse(String raw) {
    if (raw.length > 1024) {
      throw const FormatException('Contact code is too long.');
    }
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme != 'nearchat' ||
        uri.host != 'contact' ||
        uri.path.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.queryParametersAll.values.any((v) => v.length != 1) ||
        uri.queryParameters.keys.any(
          (k) => !{'v', 'id', 'name', 'hint', 'invite'}.contains(k),
        ) ||
        uri.queryParameters['v'] !=
            (uri.queryParameters.containsKey('invite') ? '2' : '1')) {
      throw const FormatException('Scan a NearChat contact QR code.');
    }
    return ContactQr(
      id: uri.queryParameters['id'] ?? '',
      name: uri.queryParameters['name'] ?? '',
      hint: uri.queryParameters['hint'],
      invite: uri.queryParameters['invite'],
    );
  }
}
