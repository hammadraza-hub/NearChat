import 'package:flutter/widgets.dart';
import '../domain/chat.dart';

/// A public contact locator. It never grants approval or carries a secret.
class ContactQr {
  ContactQr({required this.id, required this.name, this.hint}) {
    if (!_id.hasMatch(id) ||
        name.trim().isEmpty ||
        name.length > 100 ||
        name.characters.length > 40 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name) ||
        (hint != null && !_hint.hasMatch(hint!))) {
      throw const FormatException('Invalid NearChat contact code.');
    }
  }
  final String id, name;
  final String? hint;
  static final _id = RegExp(r'^[0-9a-f]{32}$');
  static final _hint = RegExp(r'^[0-9a-f]{16}$');
  Peer get peer => Peer(id, name);
  String encode() => Uri(
    scheme: 'nearchat',
    host: 'contact',
    queryParameters: {'v': '1', 'id': id, 'name': name, 'hint': ?hint},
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
          (k) => !{'v', 'id', 'name', 'hint'}.contains(k),
        ) ||
        uri.queryParameters['v'] != '1') {
      throw const FormatException('Scan a NearChat contact QR code.');
    }
    return ContactQr(
      id: uri.queryParameters['id'] ?? '',
      name: uri.queryParameters['name'] ?? '',
      hint: uri.queryParameters['hint'],
    );
  }
}

class SafetyQr {
  static String encode(String code) => 'nearchat://verify?v=1&code=$code';
  static String parse(String raw) {
    if (raw.length > 128) throw const FormatException('Invalid safety QR.');
    final uri = Uri.tryParse(raw);
    final code = uri?.queryParameters['code'] ?? '';
    if (uri == null ||
        uri.scheme != 'nearchat' ||
        uri.host != 'verify' ||
        uri.path.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.queryParameters.length != 2 ||
        uri.queryParametersAll.values.any((v) => v.length != 1) ||
        uri.queryParameters['v'] != '1' ||
        !RegExp(r'^[0-9A-F]{16}$').hasMatch(code)) {
      throw const FormatException('Scan the safety QR on the other phone.');
    }
    return code;
  }
}
