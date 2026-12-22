import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import '../domain/chat.dart';
import 'frames.dart';

/// Android owns foreground scan callbacks and the optional paired socket.
/// The BLE GATT connection still uses the same channel as iOS.
class AndroidNearby {
  AndroidNearby({this.onScanFinished});
  final void Function()? onScanFinished;
  static const channel = MethodChannel('nearchat/nearby');
  final _decoder = FrameDecoder();
  final _seen = <String>{};
  Timer? _limit;
  String? _link;
  bool _scanning = false;
  bool _closed = false;

  static Future<void> settings() => channel.invokeMethod<void>('settings');
  static Future<void> stopBackground() async {
    try {
      await channel.invokeMethod<void>('stopBackground');
    } on PlatformException {
      // Bluetooth access may have been revoked.
    } on MissingPluginException {
      // No native service exists on other platforms.
    }
  }

  static Future<Map<String, dynamic>> rangeStatus() async =>
      await channel.invokeMapMethod<String, dynamic>('rangeStatus') ?? {};

  Future<void> keepAlive() async {
    // Starting a service may be restricted when an old session is restored in
    // the background. Foreground chat must still work if Android declines it.
    try {
      await channel.invokeMethod<void>('keepAlive');
    } on PlatformException {
      // The diagnostics screen reports whether the service actually started.
    }
  }

  Future<void> setDiscoveryHint(String? hint) =>
      channel.invokeMethod<void>('discoveryHint', hint);

  Future<void> prepare(String mode, {bool requestPermission = true}) async {
    await channel.invokeMethod<void>(
      requestPermission ? 'prepare' : 'check',
      mode,
    );
  }

  Future<void> scan(
    String service,
    Future<void> Function(String) register,
    void Function(String) fail, {
    bool filtered = false,
    bool mesh = false,
    void Function(String address, int rssi)? signal,
    void Function(String address, String hint)? hint,
  }) async {
    _scanning = true;
    channel.setMethodCallHandler((call) async {
      if (!_scanning || _closed) return;
      if (call.method == 'failure') {
        fail(call.arguments as String);
      } else if (call.method == 'hint') {
        final data = call.arguments as Map;
        final value = data['hint'];
        if (value is String && RegExp(r'^[0-9a-f]{16}$').hasMatch(value)) {
          hint?.call(data['address'] as String, value);
        }
      } else if (call.method == 'signal') {
        final data = call.arguments as Map;
        signal?.call(data['address'] as String, data['rssi'] as int);
      } else if (call.method == 'found') {
        final address = call.arguments as String;
        if (!_seen.add(address)) return;
        try {
          await register(address);
        } catch (_) {
          _seen.remove(address);
          if (_scanning && !_closed) {
            fail(
              'A phone was found but Bluetooth could not open it. Try again.',
            );
          }
        }
      }
    });
    await channel.invokeMethod<void>(
      filtered ? 'scanFiltered' : 'scan',
      service,
    );
    if (!_scanning || _closed || mesh) return;
    _limit = Timer(const Duration(seconds: 25), () {
      if (!_scanning || _closed) return;
      if (_seen.isEmpty) {
        fail(
          'No Bluetooth Chat signal in 25 seconds. Keep both screens on, swap phones or use Paired phones.',
        );
      } else {
        unawaited(stopScan());
        onScanFinished?.call();
      }
    });
  }

  Future<void> stopScan() async {
    if (!_scanning) return;
    _scanning = false;
    _limit?.cancel();
    await channel.invokeMethod<void>('stopScan');
  }

  Future<void> paired(
    bool host,
    void Function(String, Packet) packet,
    void Function(Peer) found,
    void Function(String) lost,
    void Function(String) fail,
  ) async {
    channel.setMethodCallHandler((call) async {
      if (_closed) return;
      switch (call.method) {
        case 'failure':
          fail(call.arguments as String);
        case 'closed':
          lost('');
        case 'data':
          final key = _link;
          if (key == null) return;
          for (final frame in _decoder.add(call.arguments as Uint8List)) {
            packet(key, frame);
          }
      }
    });
    if (host) {
      _link = 'paired-guest';
      await channel.invokeMethod<void>('listen');
    } else {
      final peers = await channel.invokeMapMethod<String, String>('list');
      for (final entry in peers!.entries) {
        found(Peer(entry.key, entry.value));
      }
    }
  }

  Future<void> connect(String link) async {
    _link = link;
    await channel.invokeMethod<void>('connect', link);
  }

  Future<void> send(String link, Packet data) async {
    if (_closed || link != _link) throw StateError('Disconnected');
    final bytes = BytesBuilder(copy: false);
    for (final part in frames(data, payload: 512)) {
      bytes.add(part);
    }
    await channel
        .invokeMethod<void>('write', bytes.takeBytes())
        .timeout(const Duration(seconds: 5));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _scanning = false;
    _limit?.cancel();
    channel.setMethodCallHandler(null);
    await channel.invokeMethod<void>('stop');
  }
}
