import 'dart:convert';
import 'dart:typed_data';

typedef Packet = Map<String, dynamic>;
// JSON strings cannot contain unescaped newlines. Frame a bounded UTF-8 stream
// before decoding so even a split emoji survives the minimum BLE payload.
Iterable<Uint8List> frames(Packet packet, {int payload = 20}) sync* {
  final bytes = Uint8List.fromList(utf8.encode('${jsonEncode(packet)}\n'));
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
      if (!_dropping) {
        try {
          final data = jsonDecode(utf8.decode(_buffer));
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
