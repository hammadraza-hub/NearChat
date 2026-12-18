import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

import 'mesh_cipher.dart';

/// An ephemeral key offer for one peer. Authentication requires comparing the
/// resulting safety code with the other person over a trusted channel.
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

  Future<PendingMeshSession> prepare(String peerId, List<int> peerKey) async {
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
    final code = fingerprint
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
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
    return PendingMeshSession._(code, key);
  }
}

class PendingMeshSession {
  PendingMeshSession._(this.safetyCode, this._key);
  final String safetyCode;
  final SecretKey _key;
  bool _confirmed = false;

  /// Call only after the user compared this code with the intended peer.
  MeshCipher confirm(String verifiedCode) {
    if (_confirmed || verifiedCode != safetyCode) {
      throw StateError('The peer safety code has not been verified.');
    }
    _confirmed = true;
    return MeshCipher(_key);
  }
}
