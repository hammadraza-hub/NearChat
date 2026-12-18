import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

const mediaLimit = 192 * 1024;
const chunkSize = 2048;
const photoMime = 'image/jpeg';
const voiceMime = 'audio/mp4';
const mp3Mime = 'audio/mpeg';
const webVoiceMime = 'audio/webm';

class Attachment {
  Attachment(this.mime, this.size, this.digest, this.seconds) {
    if (!const [photoMime, voiceMime, mp3Mime, webVoiceMime].contains(mime) ||
        size < 12 ||
        size > mediaLimit ||
        seconds < 0 ||
        seconds > 30 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('Invalid media details');
    }
  }
  final String mime, digest;
  final int size, seconds;
  bool get photo => mime == photoMime;
  String get label => photo
      ? 'Photo'
      : seconds > 0
      ? 'Voice note'
      : 'Audio';
  String get info => '${(size / 1024).ceil()} KB';
  factory Attachment.from(Map m) =>
      Attachment(m['mime'], m['size'], m['digest'], m['seconds']);
  Map<String, dynamic> toJson() => {
    'mime': mime,
    'size': size,
    'digest': digest,
    'seconds': seconds,
  };
  factory Attachment.describe(String mime, Uint8List bytes, {int seconds = 0}) {
    final a = Attachment(
      mime,
      bytes.length,
      sha256.convert(bytes).toString(),
      seconds,
    );
    a.check(bytes);
    return a;
  }
  void check(Uint8List b) {
    if (b.length != size || sha256.convert(b).toString() != digest) {
      throw const FormatException('Incomplete attachment');
    }
    bool match(String s, [int offset = 0]) =>
        String.fromCharCodes(b, offset, offset + s.length) == s;
    final valid = switch (mime) {
      photoMime =>
        b[0] == 255 &&
            b[1] == 216 &&
            b[2] == 255 &&
            b[size - 2] == 255 &&
            b.last == 217,
      voiceMime => match('ftyp', 4),
      mp3Mime => match('ID3') || (b[0] == 255 && (b[1] & 224) == 224),
      webVoiceMime => b[0] == 26 && b[1] == 69 && b[2] == 223 && b[3] == 163,
      _ => false,
    };
    if (!valid) throw const FormatException('Unsupported media format');
  }
}

/// One contiguous transfer per link. Discard on a gap, corruption or disconnect.
class IncomingMedia {
  IncomingMedia(this.id, this.asset, this.author)
    : bytes = Uint8List(asset.size);
  final String id, author;
  final Attachment asset;
  final Uint8List bytes;
  int filled = 0;
  double get progress => filled / bytes.length;
  bool append(int offset, Object? encoded) {
    if (offset != filled || filled >= bytes.length) {
      throw const FormatException('Unexpected chunk');
    }
    final part = switch (encoded) {
      Uint8List data => data,
      String text when text.length <= 4 * ((chunkSize + 2) ~/ 3) =>
        base64Decode(text),
      _ => throw const FormatException('Invalid media data'),
    };
    if (part.length != (bytes.length - filled).clamp(1, chunkSize)) {
      throw const FormatException('Unexpected media length');
    }
    bytes.setAll(offset, part);
    filled += part.length;
    if (filled != bytes.length) return false;
    asset.check(bytes);
    return true;
  }
}
