import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

import 'mesh_cipher.dart';

/// Per-session X25519. MeshSessionExchange authenticates each key before use.
class MeshHandshake {
  MeshHandshake._(this.localId, this._keyPair, this.publicKey);

  final String localId;
  final SimpleKeyPair _keyPair;
  final List<int> publicKey;
  bool _used = false;

  static Future<MeshHandshake> create(String localId) async {
    if (localId.isEmpty || localId.length > 128) {
      throw ArgumentError('Invalid local identity.');
    }
    final pair = await X25519().newKeyPair();
    final public = await pair.extractPublicKey();
    return MeshHandshake._(localId, pair, List.unmodifiable(public.bytes));
  }

  Future<MeshKeys> prepare(String peerId, List<int> peerKey) async {
    if (_used) throw StateError('Create a new handshake for each session.');
    if (peerId.isEmpty ||
        peerId.length > 128 ||
        peerId == localId ||
        peerKey.length != 32 ||
        peerKey.any((b) => b < 0 || b > 255)) {
      throw const FormatException('Invalid peer key or identity.');
    }
    _used = true;
    final participants = <List<String>>[
      [localId, base64Encode(publicKey)],
      [peerId, base64Encode(peerKey)],
    ]..sort((a, b) => a[0].compareTo(b[0]));
    final transcript = utf8.encode(jsonEncode(['mesh-key-v1', participants]));
    final fingerprint = hashes.sha256.convert(transcript).bytes;
    final shared = await X25519().sharedSecretKey(
      keyPair: _keyPair,
      remotePublicKey: SimplePublicKey(peerKey, type: KeyPairType.x25519),
    );
    if ((await shared.extractBytes()).every((byte) => byte == 0)) {
      throw const FormatException('Invalid peer public key.');
    }
    final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      nonce: fingerprint,
      info: utf8.encode('bluetooth-chat-mesh-session-v1'),
    );
    final resume = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      nonce: fingerprint,
      info: utf8.encode('nearchat-pair-reconnect-v2'),
    );
    return MeshKeys(
      MeshCipher(key),
      base64UrlEncode(await resume.extractBytes()),
    );
  }
}

class MeshKeys {
  MeshKeys(this.cipher, this.reconnect);
  final MeshCipher cipher;
  final String reconnect;
}
