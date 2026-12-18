import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'frames.dart';

/// Encrypts an ephemeral peer session. The caller must authenticate the peer
/// and establish the shared key before constructing this object.
class MeshCipher {
  MeshCipher(this._key);

  static const _limit = 4096;
  static final _cipher = Chacha20.poly1305Aead();
  final SecretKey _key;
  final _nonces = <String>{};
  int _sent = 0;

  List<int> _aad(String origin, String destination) =>
      utf8.encode(jsonEncode(['bluetooth-chat-mesh-v1', origin, destination]));

  Future<Packet> seal(String origin, String destination, Packet payload) async {
    if (_sent >= _limit) throw StateError('Encryption session needs renewal.');
    final bytes = utf8.encode(jsonEncode(payload));
    if (bytes.length > 5000) throw const FormatException('Packet too large.');
    _sent++;
    final box = await _cipher.encrypt(
      bytes,
      secretKey: _key,
      aad: _aad(origin, destination),
    );
    return {
      't': 'sealed',
      'nonce': base64Encode(box.nonce),
      'body': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };
  }

  Future<Packet> open(String origin, String destination, Packet packet) async {
    if (packet['t'] != 'sealed' ||
        packet['nonce'] is! String ||
        packet['body'] is! String ||
        packet['mac'] is! String) {
      throw const FormatException('Invalid encrypted packet.');
    }
    final nonceId = packet['nonce'] as String;
    if (_nonces.contains(nonceId) || _nonces.length >= _limit) {
      throw StateError('Duplicate packet or encryption session needs renewal.');
    }
    final nonce = base64Decode(nonceId);
    final body = base64Decode(packet['body'] as String);
    final mac = base64Decode(packet['mac'] as String);
    if (nonce.length != 12 || mac.length != 16 || body.length > 5000) {
      throw const FormatException('Invalid encrypted packet.');
    }
    final bytes = await _cipher.decrypt(
      SecretBox(body, nonce: nonce, mac: Mac(mac)),
      secretKey: _key,
      aad: _aad(origin, destination),
    );
    if (!_nonces.add(nonceId)) throw StateError('Duplicate encrypted packet.');
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid encrypted payload.');
    }
    return value;
  }
}
