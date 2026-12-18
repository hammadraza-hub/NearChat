import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:record/record.dart';
import 'package:nearchat/domain/media.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/ui/media_widgets.dart';

const id = '0123456789abcdef0123456789abcdef';

Packet chunk(Uint8List data, {int offset = 0, bool legacy = false}) => {
  't': 'chunk',
  'id': id,
  'offset': offset,
  'data': legacy ? base64Encode(data) : data,
};

(int, int) wireSize(Uint8List bytes, {required bool legacy}) {
  int count = 0, length = 0;
  for (int i = 0; i < bytes.length; i += chunkSize) {
    final part = Uint8List.sublistView(
      bytes,
      i,
      min(i + chunkSize, bytes.length),
    );
    for (final packet in frames(
      chunk(part, offset: i, legacy: legacy),
      payload: 244,
    )) {
      count++;
      length += packet.length;
    }
  }
  return (count, length);
}

void main() {
  test(
    'photo budget holds on detailed input and reduces the number of BLE writes',
    () {
      // A reproducible textured color gradient, identical input for both encoders.
      final pixels = img.Image(width: 960, height: 720);
      final random = Random(1234);
      for (final p in pixels) {
        final noise = random.nextInt(60);
        p.setRgb(
          (p.x * 180 ~/ 960) + noise,
          (p.y * 190 ~/ 720) + noise,
          100 + noise,
        );
      }
      final source = img.encodeJpg(pixels, quality: 88);
      // Reproduce the 0.6.1 fallback passes too, so the comparison uses
      // only a JPEG the previous version actually would have sent.
      var oldPhoto = img.decodeJpg(source)!;
      var previous = img.encodeJpg(oldPhoto, quality: 76);
      for (final edge in [720, 540, 400]) {
        if (previous.length <= mediaLimit) break;
        oldPhoto = img.copyResize(oldPhoto, width: edge);
        previous = img.encodeJpg(oldPhoto, quality: 67);
      }
      expect(previous.length, lessThanOrEqualTo(mediaLimit));
      final compressed = compressPhoto(source);
      final result = img.decodeJpg(compressed)!;
      expect(result.width, lessThanOrEqualTo(photoEdge));
      expect(result.width / result.height, closeTo(4 / 3, 0.02));
      expect(compressed.length, lessThanOrEqualTo(photoBudget));
      final before = wireSize(previous, legacy: true);
      final after = wireSize(compressed, legacy: false);
      expect(after.$1, lessThan(before.$1));
      expect(after.$2, lessThan(before.$2));
      // ignore: avoid_print
      print(
        'Same image: ${previous.length} -> ${compressed.length} JPEG bytes, ${before.$1} -> ${after.$1} writes at 244 bytes, ${before.$2} -> ${after.$2} on-wire chunk bytes.',
      );
    },
  );
  test('portrait, small and invalid photos', () {
    for (final size in [(45, 73), (640, 900)]) {
      final original = img.Image(width: size.$1, height: size.$2);
      final bytes = compressPhoto(img.encodePng(original));
      final decoded = img.decodeJpg(bytes)!;
      expect(decoded.height, min(photoEdge, original.height));
      expect(decoded.width, lessThanOrEqualTo(original.width));
      expect(bytes.length, lessThanOrEqualTo(photoBudget));
    }
    expect(() => compressPhoto(Uint8List(10)), throwsFormatException);
  });
  test('mobile voice uses low bitrate mono AAC for speech', () {
    final c = voiceConfig(AudioEncoder.aacLc);
    expect(c.bitRate, 16000);
    expect(c.numChannels, 1);
    expect(c.sampleRate, 16000);
    expect(c.encoder, AudioEncoder.aacLc);
  });
  test(
    'all byte values survive fragmentation, coalescing and escaped delimiters',
    () {
      final data = Uint8List.fromList(List.generate(chunkSize, (i) => i % 256));
      for (final mtu in [20, 182, 244, 512]) {
        final parts = frames(chunk(data, offset: 4096), payload: mtu).toList();
        expect(
          parts.length,
          lessThan(frames(chunk(data, legacy: true), payload: mtu).length),
        );
        expect(parts.every((p) => p.length <= mtu), isTrue);
        final decoder = FrameDecoder();
        final packets = parts.expand(decoder.add).toList();
        expect(packets.single['id'], id);
        expect(packets.single['offset'], 4096);
        expect(packets.single['data'], data);
      }
      final bytes = [
        ...frames(chunk(data)).expand((p) => p),
        ...frames({'t': 'ack', 'id': id}).expand((p) => p),
      ];
      final decoded = FrameDecoder().add(bytes).toList();
      expect(decoded.length, 2);
      expect(decoded[0]['data'], data);
      expect(decoded[1]['t'], 'ack');
    },
  );
  test(
    'malformed frames do not swallow the next message, and oversized payloads fail',
    () {
      final bytes = [
        0,
        10,
        0,
        ...id.codeUnits,
        48,
        58,
        27,
        10,
        0,
        ...id.codeUnits,
        48,
        58,
        27,
        9,
        10,
        ...frames({'t': 'ack', 'id': id}).expand((p) => p),
      ];
      expect(FrameDecoder().add(bytes).single['t'], 'ack');
      expect(
        () => frames(chunk(Uint8List(chunkSize + 1))).toList(),
        throwsFormatException,
      );
      final repeated = Uint8List.fromList(List.filled(chunkSize, 10));
      final packet = frames(chunk(repeated)).expand(FrameDecoder().add).single;
      expect(base64Decode(packet['data']), repeated);
    },
  );
}
