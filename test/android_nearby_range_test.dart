import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/android_nearby.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = AndroidNearby.channel;
  late List<String> calls;
  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> event(String method, Object? args) async {
    final done = <bool>[];
    messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, args)),
      (_) => done.add(true),
    );
    for (var i = 0; i < 20 && done.isEmpty; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(done, isNotEmpty);
  }

  test(
    'mesh sightings refresh signal without duplicate registration; stopScan leaves session alive',
    () async {
      final adapter = AndroidNearby();
      var registrations = 0;
      final signals = <int>[];
      await adapter.scan(
        'test-service',
        (_) async {
          registrations++;
        },
        (_) {},
        mesh: true,
        filtered: true,
        signal: (_, rssi) => signals.add(rssi),
      );
      await event('found', 'AA:BB:CC:DD:EE:FF');
      await event('signal', {'address': 'AA:BB:CC:DD:EE:FF', 'rssi': -65});
      await event('found', 'AA:BB:CC:DD:EE:FF');
      await event('signal', {'address': 'AA:BB:CC:DD:EE:FF', 'rssi': -85});
      expect(registrations, 1);
      expect(signals, [-65, -85]);
      await adapter.stopScan();
      expect(calls, ['scanFiltered', 'stopScan']);
      await adapter.close();
      expect(calls.last, 'stop');
    },
  );

  test('transient device registration retries on its next sighting', () async {
    final adapter = AndroidNearby();
    var attempts = 0;
    await adapter.scan(
      'test-service',
      (_) async {
        if (++attempts == 1) throw StateError('temporary');
      },
      (_) {},
      mesh: true,
    );
    await event('found', 'AA:BB:CC:DD:EE:FF');
    await event('found', 'AA:BB:CC:DD:EE:FF');
    expect(attempts, 2);
    await adapter.close();
  });

  test('discovery hints are optional and invalid hints are ignored', () async {
    final adapter = AndroidNearby();
    final hints = <String>[];
    await adapter.scan(
      'test-service',
      (_) async {},
      (_) {},
      mesh: true,
      hint: (_, value) => hints.add(value),
    );
    await event('hint', {
      'address': 'AA:BB:CC:DD:EE:FF',
      'hint': '1234567890abcdef',
    });
    await event('hint', {'address': 'AA:BB:CC:DD:EE:FF', 'hint': 'not-a-hint'});
    expect(hints, ['1234567890abcdef']);
    await adapter.close();
  });

  test('background service refusal does not prevent foreground chat', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'keepAlive') {
        throw PlatformException(code: 'backgroundRestricted');
      }
      return null;
    });
    final adapter = AndroidNearby();
    await adapter.keepAlive();
    await adapter.close();
  });
}
