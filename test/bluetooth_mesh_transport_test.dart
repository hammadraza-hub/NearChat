import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:async';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart' as ble;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/domain/media.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/services/bluetooth_mesh_router.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/mesh_cipher.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'live_mesh_chat_test.dart' as live;
import 'offline_test.dart' show Memory;
import 'receipts_test.dart' show MemoryVault;

class FakePeer implements ble.Peripheral, ble.Central {
  FakePeer(String id) : uuid = ble.UUID.fromString(id);
  @override
  final ble.UUID uuid;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeWrite implements ble.GATTWriteRequest {
  FakeWrite(this.value);
  @override
  final Uint8List value;
  @override
  int get offset => 0;
}

class FakeHost implements ble.PeripheralManager {
  int serviceFailures = 0;
  int serviceAttempts = 0;
  void Function(ble.Central, Uint8List)? onNotify;
  int notifyLength = 244;
  final writes =
      StreamController<ble.GATTCharacteristicWriteRequestedEventArgs>.broadcast(
        sync: true,
      );
  final notify =
      StreamController<
        ble.GATTCharacteristicNotifyStateChangedEventArgs
      >.broadcast(sync: true);
  late ble.GATTCharacteristic pipe;
  final sent = <Uint8List>[];
  bool advertising = false;
  @override
  ble.BluetoothLowEnergyState get state =>
      ble.BluetoothLowEnergyState.poweredOn;
  @override
  Stream<ble.BluetoothLowEnergyStateChangedEventArgs> get stateChanged =>
      const Stream.empty();
  @override
  Stream<ble.CentralConnectionStateChangedEventArgs>
  get connectionStateChanged => const Stream.empty();
  @override
  Stream<ble.GATTCharacteristicWriteRequestedEventArgs>
  get characteristicWriteRequested => writes.stream;
  @override
  Stream<ble.GATTCharacteristicNotifyStateChangedEventArgs>
  get characteristicNotifyStateChanged => notify.stream;
  @override
  Future<void> removeAllServices() async {
    serviceAttempts++;
    if (serviceFailures > 0) {
      serviceFailures--;
      throw PlatformException(
        code: 'error',
        message: 'java.lang.IllegalStateException',
      );
    }
  }

  @override
  Future<void> addService(ble.GATTService service) async {
    pipe = service.characteristics.single;
  }

  @override
  Future<void> startAdvertising(ble.Advertisement advertisement) async {
    advertising = true;
  }

  @override
  Future<void> stopAdvertising() async {
    advertising = false;
  }

  @override
  Future<void> respondWriteRequest(ble.GATTWriteRequest request) async {}
  @override
  Future<void> respondWriteRequestWithError(
    ble.GATTWriteRequest request, {
    required ble.GATTError error,
  }) async {}
  @override
  Future<int> getMaximumNotifyLength(ble.Central central) async => notifyLength;
  @override
  Future<void> notifyCharacteristic(
    ble.Central central,
    ble.GATTCharacteristic characteristic, {
    required Uint8List value,
  }) async {
    sent.add(value);
    onNotify?.call(central, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeClient implements ble.CentralManager {
  void Function(ble.Peripheral, Uint8List)? onWrite;
  FakeClient(this.remoteService);
  final ble.GATTService Function() remoteService;
  final discoveries = StreamController<ble.DiscoveredEventArgs>.broadcast(
    sync: true,
  );
  final connections =
      StreamController<ble.PeripheralConnectionStateChangedEventArgs>.broadcast(
        sync: true,
      );
  final notifications =
      StreamController<ble.GATTCharacteristicNotifiedEventArgs>.broadcast(
        sync: true,
      );
  final sent = <Uint8List>[];
  bool scanning = false;
  @override
  ble.BluetoothLowEnergyState get state =>
      ble.BluetoothLowEnergyState.poweredOn;
  @override
  Stream<ble.BluetoothLowEnergyStateChangedEventArgs> get stateChanged =>
      const Stream.empty();
  @override
  Stream<ble.DiscoveredEventArgs> get discovered => discoveries.stream;
  @override
  Stream<ble.PeripheralConnectionStateChangedEventArgs>
  get connectionStateChanged => connections.stream;
  @override
  Stream<ble.GATTCharacteristicNotifiedEventArgs> get characteristicNotified =>
      notifications.stream;
  @override
  Future<void> startDiscovery({List<ble.UUID>? serviceUUIDs}) async {
    scanning = true;
  }

  @override
  Future<void> stopDiscovery() async {
    scanning = false;
  }

  @override
  Future<void> connect(ble.Peripheral peripheral) async {}
  @override
  Future<void> disconnect(ble.Peripheral peripheral) async {}
  @override
  Future<List<ble.GATTService>> discoverGATT(ble.Peripheral peripheral) async =>
      [remoteService()];
  @override
  Future<void> setCharacteristicNotifyState(
    ble.Peripheral peripheral,
    ble.GATTCharacteristic characteristic, {
    required bool state,
  }) async {}
  @override
  Future<int> getMaximumWriteLength(
    ble.Peripheral peripheral, {
    required ble.GATTCharacteristicWriteType type,
  }) async => 244;
  @override
  Future<void> writeCharacteristic(
    ble.Peripheral peripheral,
    ble.GATTCharacteristic characteristic, {
    required Uint8List value,
    required ble.GATTCharacteristicWriteType type,
  }) async {
    sent.add(value);
    onWrite?.call(peripheral, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Exercise the mobile entry point even when the test runner is a browser.
class _MobileApp extends AppState {
  _MobileApp(
    super.preferences, {
    super.transport,
    super.history,
    super.mediaVault,
  });

  @override
  bool get demo => false;
}

// Simulate only the OS Bluetooth managers. The app builds, fragments, routes
// and decodes the frames, using different local link IDs at each endpoint.
class _Phone {
  _Phone(int n) : peer = FakePeer('00000000-0000-0000-0000-00000000000$n');
  final FakePeer peer;
  final host = FakeHost();
  final vault = MemoryVault();
  late final AppState app;
  late _Phone target;
  late final client = FakeClient(
    () => ble.GATTService(
      uuid: BluetoothRadio.meshService,
      isPrimary: true,
      includedServices: [],
      characteristics: [target.host.pipe],
    ),
  );

  Future<void> start(String name) async {
    SharedPreferences.setMockInitialValues({
      'profile.name': name,
      'bluetooth.relayAllowed': true,
      'legal.acceptedTermsVersion': 1,
    });
    app = _MobileApp(
      await SharedPreferences.getInstance(),
      transport: BluetoothRadio(
        createPeripheralManager: () => host,
        createCentralManager: () => client,
      ),
      history: Memory(),
      mediaVault: vault,
    );
    await app.load();
    await app.startMesh();
    addTearDown(() async {
      if (app.active) await app.stop();
      app.dispose();
      await host.writes.close();
      await host.notify.close();
      await client.connections.close();
      await client.discoveries.close();
      await client.notifications.close();
    });
    expect(host.advertising && client.scanning, isTrue);
  }

  Future<void> connect(_Phone other) async {
    target = other;
    client.onWrite = (peripheral, value) {
      expect(peripheral, other.peer);
      other.host.writes.add(
        ble.GATTCharacteristicWriteRequestedEventArgs(
          peer,
          other.host.pipe,
          FakeWrite(value),
        ),
      );
    };
    other.host.onNotify = (central, value) {
      expect(central, peer);
      expect(value.length, lessThanOrEqualTo(other.host.notifyLength));
      client.notifications.add(
        ble.GATTCharacteristicNotifiedEventArgs(
          other.peer,
          other.host.pipe,
          value,
        ),
      );
    };
    client.discoveries.add(
      ble.DiscoveredEventArgs(other.peer, -40, ble.Advertisement()),
    );
    // Discovery alone must establish the radio link on both phones.
    await live.until(
      () =>
          app.mesh!.paths.containsKey(other.app.identity) &&
          other.app.mesh!.paths.containsKey(app.identity),
    );
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Android relay permission stays off after denial and saves after a successful retry',
    () async {
      const channel = MethodChannel('nearchat/nearby');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var denied = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'prepare');
        expect(call.arguments, 'mesh');
        if (denied) {
          throw PlatformException(
            code: 'permission',
            message: 'Allow nearby devices',
          );
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      final app = _MobileApp(
        await SharedPreferences.getInstance(),
        transport: BluetoothRadio(useAndroidAdapter: true),
      );
      addTearDown(app.dispose);
      await expectLater(app.allowRelay(), throwsA(isA<PlatformException>()));
      expect(app.relayAllowed, isFalse);
      await app.startMesh();
      expect(app.mesh, isNull);
      denied = false;
      await app.allowRelay();
      expect(app.relayAllowed, isTrue);
    },
  );
  test('Android retries a temporary unavailable GATT service', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('nearchat/nearby');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final host = FakeHost()..serviceFailures = 1;
    final radio = BluetoothRadio(
      useAndroidAdapter: true,
      createPeripheralManager: () => host,
    );
    await radio.start(true, (_, _) {}, (_) {}, (_) {});
    expect(host.serviceAttempts, 2);
    expect(host.advertising, isTrue);
    await radio.stop();
  });

  test('Android explains a persistent GATT service failure', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('nearchat/nearby');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final host = FakeHost()..serviceFailures = 3;
    final radio = BluetoothRadio(
      useAndroidAdapter: true,
      createPeripheralManager: () => host,
    );
    await expectLater(
      radio.start(true, (_, _) {}, (_) {}, (_) {}),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Bluetooth chat service'),
        ),
      ),
    );
    expect(host.serviceAttempts, 3);
    await radio.stop();
  });
  test(
    'three Bluetooth radios carry encrypted text, photo and receipts through mixed GATT links',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final a = _Phone(1), b = _Phone(2), c = _Phone(3);
      b.host.notifyLength = 20;
      await a.start('Alice');
      await b.start('Bob');
      await c.start('Carol');
      await a.connect(b);
      await b.connect(c);
      await live.until(
        () =>
            a.app.mesh!.paths.containsKey(c.app.identity) &&
            c.app.mesh!.paths.containsKey(a.app.identity),
      );
      await live.pair(a.app, c.app);
      final first = a.app.conversations.single,
          last = c.app.conversations.single;
      a.app.send(first, 'سلام from A');
      await live.until(
        () => first.messages.single.status == MessageStatus.delivered,
      );
      expect(last.messages.single.text, 'سلام from A');
      c.app.markRead(last, last.messages.single);
      await live.until(
        () => first.messages.single.status == MessageStatus.read,
      );
      final bytes = Uint8List.fromList([
        255,
        216,
        255,
        ...List.filled(9300, 42),
        255,
        217,
      ]);
      final photo = Attachment.describe(photoMime, bytes);
      await c.app.sendMedia(last, photo, bytes);
      await live.until(
        () => last.messages.last.status == MessageStatus.delivered,
      );
      expect(a.vault.files[photo.digest], bytes);
      expect(b.vault.files, isEmpty);
      expect(b.app.conversations, isEmpty);
      expect(b.host.sent.length, greaterThan(450));
      final relayed = b.client.sent.expand(FrameDecoder().add).toList();
      expect(relayed.any((frame) => frame['t'] == 'mesh'), isTrue);
      expect(relayed.join(), isNot(contains('سلام from A')));
      b.client.connections.add(
        ble.PeripheralConnectionStateChangedEventArgs(
          c.peer,
          ble.ConnectionState.disconnected,
        ),
      );
      await live.until(() => !a.app.online(first));
      expect(a.app.mesh!.paths.containsKey(b.app.identity), isTrue);
    },
  );
  test('mesh transport accepts incoming and outgoing links together', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final host = FakeHost();
    final client = FakeClient(
      () => ble.GATTService(
        uuid: BluetoothRadio.meshService,
        isPrimary: true,
        includedServices: [],
        characteristics: [host.pipe],
      ),
    );
    final radio = BluetoothRadio(
      createPeripheralManager: () => host,
      createCentralManager: () => client,
    )..meshMode = true;
    final found = <String>[];
    final received = <String, Packet>{};
    final lost = <String>[];
    await radio.start(
      true,
      (link, packet) => received[link] = packet,
      (peer) => found.add(peer.id),
      lost.add,
    );
    expect(host.advertising, isTrue);
    expect(client.scanning, isTrue);
    final remote = FakePeer('00000000-0000-0000-0000-000000000001');
    final guest = FakePeer('00000000-0000-0000-0000-000000000002');
    client.discoveries.add(
      ble.DiscoveredEventArgs(remote, -40, ble.Advertisement()),
    );
    await radio.join(found.single);
    for (final part in frames({'t': 'incoming'})) {
      host.writes.add(
        ble.GATTCharacteristicWriteRequestedEventArgs(
          guest,
          host.pipe,
          FakeWrite(part),
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }
    expect(received['in:${guest.uuid}']?['t'], 'incoming');
    await radio.send(found.single, {'t': 'outgoing'});
    await radio.send('in:${guest.uuid}', {'t': 'reply'});
    expect(client.sent.expand(FrameDecoder().add).single['t'], 'outgoing');
    expect(host.sent.expand(FrameDecoder().add).single['t'], 'reply');
    client.connections.add(
      ble.PeripheralConnectionStateChangedEventArgs(
        remote,
        ble.ConnectionState.disconnected,
      ),
    );
    expect(lost, contains(found.single));
    await expectLater(
      radio.send(found.single, {'t': 'late'}),
      throwsStateError,
    );
    await radio.send('in:${guest.uuid}', {'t': 'still connected'});
    await radio.stop();
    expect(host.advertising, isFalse);
  });

  test('classic paired mode cannot silently be used for mesh', () async {
    final radio = BluetoothRadio()
      ..meshMode = true
      ..paired = true;
    await expectLater(
      radio.start(true, (_, _) {}, (_) {}, (_) {}),
      throwsStateError,
    );
  });

  test('router forwards an approved packet through BluetoothRadio', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final host = FakeHost();
    final client = FakeClient(
      () => ble.GATTService(
        uuid: BluetoothRadio.meshService,
        isPrimary: true,
        includedServices: [],
        characteristics: [host.pipe],
      ),
    );
    final radio = BluetoothRadio(
      createPeripheralManager: () => host,
      createCentralManager: () => client,
    );
    final found = <String>[];
    final errors = <Object>[];
    final router = BluetoothMeshRouter(
      radio: radio,
      localId: 'relay',
      sessionFor: (_) => null,
      onDirectPacket: (_, _) {},
      onFound: (peer) => found.add(peer.id),
      onLost: (_) {},
      onDeliver: (_, _) {},
      onError: errors.add,
    );
    await router.start();
    final remote = FakePeer('00000000-0000-0000-0000-000000000001');
    final guest = FakePeer('00000000-0000-0000-0000-000000000002');
    client.discoveries.add(
      ble.DiscoveredEventArgs(remote, -40, ble.Advertisement()),
    );
    await router.join(found.single);
    router.approveLink(found.single);
    Future<void> receive(Packet packet) async {
      for (final part in frames(packet)) {
        host.writes.add(
          ble.GATTCharacteristicWriteRequestedEventArgs(
            guest,
            host.pipe,
            FakeWrite(part),
          ),
        );
        await Future<void>.delayed(Duration.zero);
      }
    }

    await receive({'t': 'ask'});
    router.approveLink('in:${guest.uuid}');
    final payload = await MeshCipher(
      SecretKey(List<int>.filled(32, 9)),
    ).seal('alice', 'carol', {'t': 'msg', 'text': 'private'});
    await receive({
      't': 'mesh',
      'id': '0123456789abcdef0123456789abcdef',
      'from': 'alice',
      'to': 'carol',
      'hops': 3,
      'payload': payload,
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final forwarded = client.sent.expand(FrameDecoder().add).single;
    expect(forwarded['hops'], 2);
    expect(forwarded.toString(), isNot(contains('private')));
    expect(errors, isEmpty);
    await router.stop();
  });
}
