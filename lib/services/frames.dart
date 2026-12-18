import 'dart:convert';
import 'dart:typed_data';
import '../domain/media.dart';

typedef Packet = Map<String, dynamic>;

// Zero identifies a binary chunk. Keep the newline delimiter so a damaged
// packet cannot shift the boundary of the next text or attachment frame.
const _escape = 27;
final _messageId = RegExp(r'^[0-9a-f]{32}$');

Uint8List _encode(Packet packet) {
  final data = packet['data'];
  if (packet['t'] != 'chunk' || data is! Uint8List) {
    return utf8.encode('${jsonEncode(packet)}\n');
  }
  final String id = packet['id'];
  final int offset = packet['offset'];
  if (!_messageId.hasMatch(id) ||
      offset < 0 ||
      offset >= mediaLimit ||
      data.isEmpty ||
      data.length > chunkSize) {
    throw const FormatException('Invalid media frame');
  }
  final bytes = <int>[0, ...id.codeUnits, ...offset.toString().codeUnits, 58];
  for (final b in data) {
    if (b == 10 || b == _escape) {
      bytes.add(_escape);
      bytes.add(b ^ 32);
    } else {
      bytes.add(b);
    }
  }
  bytes.add(10);
  // Repeated escape bytes can make binary larger than the legacy encoding.
  if (bytes.length > 4 * ((data.length + 2) ~/ 3) + 75) {
    return utf8.encode(
      '${jsonEncode({...packet, 'data': base64Encode(data)})}\n',
    );
  }
  return Uint8List.fromList(bytes);
}

Packet _decodeChunk(List<int> bytes) {
  final colon = bytes.indexOf(58, 33);
  if (colon < 34 || colon > 39) {
    throw const FormatException('Bad media header');
  }
  final id = String.fromCharCodes(bytes, 1, 33);
  final offset = int.parse(String.fromCharCodes(bytes, 33, colon), radix: 10);
  if (!_messageId.hasMatch(id) || offset < 0 || offset >= mediaLimit) {
    throw const FormatException('Bad media address');
  }
  final data = <int>[];
  for (int i = colon + 1; i < bytes.length; i++) {
    var b = bytes[i];
    if (b == _escape) {
      if (++i == bytes.length) throw const FormatException('Truncated escape');
      b = bytes[i] ^ 32;
      if (b != 10 && b != _escape) throw const FormatException('Bad escape');
    }
    if (data.length >= chunkSize) {
      throw const FormatException('Oversized chunk');
    }
    data.add(b);
  }
  if (data.isEmpty) throw const FormatException('Empty chunk');
  return {
    't': 'chunk',
    'id': id,
    'offset': offset,
    'data': Uint8List.fromList(data),
  };
}

Iterable<Uint8List> frames(Packet packet, {int payload = 20}) sync* {
  final bytes = _encode(packet);
  if (bytes.length > 8192) {
    throw const FormatException('Packet too long');
  }
  payload = payload.clamp(20, 512);
  for (int i = 0; i < bytes.length; i += payload) {
    yield Uint8List.sublistView(bytes, i, (i + payload).clamp(0, bytes.length));
  }
}

class FrameDecoder {
  final _buffer = <int>[];
  bool _dropping = false;
  Iterable<Packet> add(List<int> bytes) sync* {
    for (final b in bytes) {
      if (b != 10) {
        if (_buffer.length >= 8192) {
          _dropping = true;
          _buffer.clear();
        }
        if (!_dropping) {
          _buffer.add(b);
        }
        continue;
      }
      if (!_dropping && _buffer.isNotEmpty) {
        try {
          final data = _buffer.first == 0
              ? _decodeChunk(_buffer)
              : jsonDecode(utf8.decode(_buffer));
          if (data is Packet) {
            yield data;
          }
        } on FormatException {
          /* Ignore malformed frames. */
        }
      }
      _buffer.clear();
      _dropping = false;
    }
  }
}
