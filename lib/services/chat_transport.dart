import 'dart:async';
import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../domain/chat.dart';
import 'frames.dart';
import 'android_nearby.dart';

class DemoTransport {
  static const peers = [
    Peer('demo-ali', 'Ali'),
    Peer('demo-sara', 'Sara'),
    Peer('demo-ahmed', 'Ahmed'),
  ];
}

typedef Receive = void Function(String link, Packet packet);

abstract interface class Radio {
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) lost,
  );
  Future<void> join(String link);
  Future<void> send(String link, Packet data);
  Future<void> stop();
}

abstract interface class LinkSignalSource {
  int? signalFor(String link);
}

abstract interface class PeerHintSource {
  String? hintFor(String link);
}

class BluetoothRadio implements Radio, LinkSignalSource, PeerHintSource {
  BluetoothRadio({
    PeripheralManager Function()? createPeripheralManager,
    CentralManager Function()? createCentralManager,
    bool? useAndroidAdapter,
  }) : _useAndroidAdapter = useAndroidAdapter ?? isAndroid,
       _createPeripheralManager =
           createPeripheralManager ?? PeripheralManager.new,
       _createCentralManager = createCentralManager ?? CentralManager.new;

  final PeripheralManager Function() _createPeripheralManager;
  final CentralManager Function() _createCentralManager;
  final bool _useAndroidAdapter;
  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool paired = false;
  bool automatic = false;
  bool backgroundScan = false;

  /// Enables simultaneous advertising and an outgoing GATT connection.
  /// The caller must separately approve peers and route packets.
  bool meshMode = false;
  String? discoveryHint;
  final _hints = <String, String>{};
  @override
  String? hintFor(String link) =>
      _hints[link.replaceFirst(RegExp(r'^(in:|out:)'), '').toLowerCase()];
  bool _backgroundRequested = false;
  Future<void> stopBackgroundService() async {
    if (!_backgroundRequested) return;
    _backgroundRequested = false;
    await AndroidNearby.stopBackground();
  }

  final _signals = <String, (int, DateTime)>{};
  @override
  int? signalFor(String link) {
    final address = link.replaceFirst(RegExp(r'^(in:|out:)'), '').toLowerCase();
    final sample = _signals[address];
    return sample != null && DateTime.now().difference(sample.$2).inSeconds < 30
        ? sample.$1
        : null;
  }

  AndroidNearby? _android;
  void Function(String)? onFailure;
  void Function()? onScanFinished;
  static final service = UUID.fromString(
    'a4c29c83-7081-459d-8ff9-d21a1ebc5c25',
  );
  static final meshService = UUID.fromString(
    '62daf170-8ea5-4371-8e63-10adfb09121b',
  );
  UUID get _service => meshMode ? meshService : service;
  static final channel = UUID.fromString(
    'dcbd2874-cbe3-4402-838a-80241fbe4844',
  );
  final _payloads = <String, int>{};
  final _devices = <String, Peripheral>{};
  final _guests = <String, Central>{};
  final _frames = <String, FrameDecoder>{};
  final _subs = <StreamSubscription<dynamic>>[];
  PeripheralManager? _host;
  CentralManager? _client;
  GATTCharacteristic? _hostPipe;
  GATTCharacteristic? _clientPipe;
  final _linkVersions = <String, int>{};
  String? _link;
  Future<void> _out = Future.value();
  int _epoch = 0;
  static bool get supported =>
      !kIsWeb &&
      [
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform);

  Future<void> requestRelayAccess() async {
    if (_useAndroidAdapter) {
      await AndroidNearby().prepare('mesh');
    } else {
      await _prepare(_createCentralManager());
      await _prepare(_createPeripheralManager());
    }
  }

  Future<void> _prepare(BluetoothLowEnergyManager manager) async {
    if (manager.state == BluetoothLowEnergyState.unknown) {
      try {
        await manager.stateChanged.first.timeout(const Duration(seconds: 3));
      } on TimeoutException {
        /* Recheck below. */
      }
    }
    if (_useAndroidAdapter &&
        manager.state == BluetoothLowEnergyState.unauthorized) {
      if (await manager.authorize() &&
          manager.state == BluetoothLowEnergyState.unauthorized) {
        try {
          await manager.stateChanged
              .firstWhere(
                (e) => e.state != BluetoothLowEnergyState.unauthorized,
              )
              .timeout(const Duration(seconds: 4));
        } on TimeoutException {
          // Use the manager's actual state below.
        }
      }
    }
    switch (manager.state) {
      case BluetoothLowEnergyState.poweredOn:
        return;
      case BluetoothLowEnergyState.unauthorized:
        throw StateError(
          'Allow Bluetooth and nearby devices in Settings, then try again.',
        );
      case BluetoothLowEnergyState.unsupported:
        throw StateError('Bluetooth LE is not supported on this phone.');
      default:
        throw StateError('Turn on Bluetooth, then try again.');
    }
  }

  @override
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) lost,
  ) async {
    void decode(String key, List<int> bytes) {
      for (final p in _frames.putIfAbsent(key, FrameDecoder.new).add(bytes)) {
        onPacket(key, p);
      }
    }

    String incomingKey(String key) => meshMode ? 'in:$key' : key;
    String outgoingKey(String key) => meshMode ? 'out:$key' : key;

    final epoch = _epoch;
    void drop(String key) {
      if (_epoch != epoch || (key != _link && !_guests.containsKey(key))) {
        return;
      }
      _linkVersions[key] = (_linkVersions[key] ?? 0) + 1;
      _guests.remove(key);
      if (meshMode && key == _link) {
        _link = null;
        _clientPipe = null;
      }
      _payloads.remove(key);
      _frames.remove(key);
      lost(key);
    }

    void fail(String reason) {
      if (epoch == _epoch) onFailure?.call(reason);
    }

    if (paired && meshMode) {
      throw StateError('Paired Bluetooth does not support mesh connections.');
    }
    if (_useAndroidAdapter) {
      final android = _android = AndroidNearby(
        onScanFinished: () {
          if (epoch == _epoch) onScanFinished?.call();
        },
      );
      await android.prepare(
        paired
            ? 'paired'
            : meshMode
            ? 'mesh'
            : host
            ? 'host'
            : 'scan',
        requestPermission: !automatic,
      );
      await android.keepAlive();
      _backgroundRequested = true;
      discoveryHint = meshMode ? freshId().substring(0, 16) : null;
      await android.setDiscoveryHint(discoveryHint);
      if (paired) {
        await android.paired(host, onPacket, found, lost, fail);
        return;
      }
    }
    if (host || meshMode) {
      final m = _host = _createPeripheralManager();
      await _prepare(m);
      final pipe = _hostPipe = GATTCharacteristic.mutable(
        uuid: channel,
        properties: [
          GATTCharacteristicProperty.write,
          GATTCharacteristicProperty.notify,
        ],
        permissions: [GATTCharacteristicPermission.write],
        descriptors: [],
      );
      final service = GATTService(
        uuid: _service,
        isPrimary: true,
        includedServices: [],
        characteristics: [pipe],
      );
      for (var attempt = 0; ; attempt++) {
        try {
          await m.removeAllServices();
          await m.addService(service);
          break;
        } on PlatformException catch (e) {
          final detail = '${e.code} ${e.message}';
          if (!_useAndroidAdapter ||
              !detail.contains('IllegalStateException')) {
            rethrow;
          }
          if (attempt >= 2) {
            throw StateError(
              'Could not open Bluetooth chat service. Turn Bluetooth off and on, then try again. If it continues, restart the phone.',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 600));
          if (_epoch != epoch) throw StateError('Bluetooth session stopped.');
        }
      }
      _subs.add(
        m.characteristicNotifyStateChanged.listen((e) {
          if (e.characteristic.uuid == channel && !e.state) {
            drop(incomingKey(e.central.uuid.toString()));
          }
        }),
      );
      if (_useAndroidAdapter) {
        _subs.add(
          m.connectionStateChanged.listen((e) {
            if (e.state == ConnectionState.disconnected) {
              drop(incomingKey(e.central.uuid.toString()));
            }
          }),
        );
      }
      _subs.add(
        m.characteristicWriteRequested.listen((e) async {
          final key = incomingKey(e.central.uuid.toString());
          final linkVersion = _linkVersions[key] ?? 0;
          try {
            if (e.characteristic.uuid != channel ||
                e.request.offset != 0 ||
                (!_guests.containsKey(key) && _guests.length >= 12)) {
              await m.respondWriteRequestWithError(
                e.request,
                error: GATTError.requestNotSupported,
              );
              return;
            }
            _guests[key] = e.central;
            await m.respondWriteRequest(e.request);
            if (_epoch == epoch &&
                _host == m &&
                (_linkVersions[key] ?? 0) == linkVersion) {
              decode(key, e.request.value);
            }
          } catch (_) {
            drop(key);
          }
        }),
      );
      try {
        await m
            .startAdvertising(Advertisement(serviceUUIDs: [_service]))
            .timeout(
              const Duration(seconds: 10),
              onTimeout: () => throw StateError(
                'Bluetooth advertising did not start. Try hosting on the other phone.',
              ),
            );
      } on PlatformException catch (e) {
        if ('${e.code} ${e.message}'.contains('IllegalStateException')) {
          throw StateError(
            'Bluetooth advertising could not start. Turn Bluetooth off and on, then try again. If it continues, restart the phone.',
          );
        }
        rethrow;
      }
    }
    if (!host || meshMode) {
      final m = _client = _createCentralManager();
      await _prepare(m);
      void register(Peripheral peripheral) {
        if (_epoch != epoch || (!meshMode && _link != null)) return;
        final key = outgoingKey(peripheral.uuid.toString());
        if (_devices.containsKey(key)) return;
        _devices[key] = peripheral;
        found(
          Peer(
            key,
            'Bluetooth Chat • ${key.substring(key.length - 4).toUpperCase()}',
          ),
        );
      }

      if (!_useAndroidAdapter) {
        _subs.add(m.discovered.listen((e) => register(e.peripheral)));
      }
      _subs.add(
        m.connectionStateChanged.listen((e) {
          final key = outgoingKey(e.peripheral.uuid.toString());
          if (e.state == ConnectionState.disconnected && key == _link) {
            drop(key);
          }
        }),
      );
      _subs.add(
        m.characteristicNotified.listen((e) {
          if (outgoingKey(e.peripheral.uuid.toString()) == _link &&
              e.characteristic.uuid == channel) {
            decode(_link!, e.value);
          }
        }),
      );
      if (_useAndroidAdapter) {
        await _android!.scan(
          _service.toString(),
          (address) async {
            register(
              await m
                  .getPeripheral(address)
                  .timeout(const Duration(seconds: 5)),
            );
          },
          fail,
          filtered: backgroundScan || meshMode,
          mesh: meshMode,
          hint: (address, hint) {
            final key = UUID.fromAddress(address).toString().toLowerCase();
            if (_hints.length >= 128 && !_hints.containsKey(key)) {
              _hints.remove(_hints.keys.first);
            }
            _hints[key] = hint;
          },
          signal: (address, rssi) {
            final key = UUID.fromAddress(address).toString().toLowerCase();
            final old = _signals[key];
            if (_signals.length >= 128 && old == null) {
              _signals.remove(_signals.keys.first);
            }
            _signals[key] = (
              old == null ? rssi : ((old.$1 * 3 + rssi) / 4).round(),
              DateTime.now(),
            );
          },
        );
      } else {
        await m.startDiscovery(serviceUUIDs: [_service]);
      }
    }
    for (final manager in [
      _host,
      _client,
    ].whereType<BluetoothLowEnergyManager>()) {
      _subs.add(
        manager.stateChanged.listen((e) {
          if (e.state != BluetoothLowEnergyState.poweredOn) lost('');
        }),
      );
    }
  }

  @override
  Future<void> join(String link) async {
    if (paired) return _android!.connect(link);
    final m = _client;
    final device = _devices[link];
    if (m == null || device == null || _link != null) {
      throw StateError('Bluetooth link is unavailable.');
    }
    _link = link;
    final epoch = _epoch, version = _linkVersions[link];
    void check() {
      if (epoch != _epoch || _link != link || _linkVersions[link] != version) {
        throw StateError('Bluetooth link closed.');
      }
    }

    try {
      if (!meshMode && _useAndroidAdapter) {
        await _android!.stopScan();
      } else if (!meshMode) {
        await m.stopDiscovery();
      }
      check();
      await m.connect(device).timeout(const Duration(seconds: 15));
      check();
      if (_useAndroidAdapter) {
        try {
          await m
              .requestMTU(device, mtu: 517)
              .timeout(const Duration(seconds: 4));
        } catch (_) {
          /* Fall back to the negotiated default. */
        }
      }
      check();
      final list = await m
          .discoverGATT(device)
          .timeout(const Duration(seconds: 8));
      check();
      final pipe = list
          .firstWhere((s) => s.uuid == _service)
          .characteristics
          .firstWhere((c) => c.uuid == channel);
      await m
          .setCharacteristicNotifyState(device, pipe, state: true)
          .timeout(const Duration(seconds: 6));
      check();
      _clientPipe = pipe;
    } catch (_) {
      if (epoch == _epoch && _link == link && _linkVersions[link] == version) {
        await leave(link);
      }
      rethrow;
    }
  }

  Future<void> leave(String link) async {
    if (link != _link) return;
    final device = _devices[link]!;
    _link = null;
    _clientPipe = null;
    _linkVersions[link] = (_linkVersions[link] ?? 0) + 1;
    _frames.remove(link);
    _payloads.remove(link);
    try {
      await _client!.disconnect(device).timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  @override
  Future<void> send(String link, Packet data) =>
      sendWhileLive(link, data, () => true);

  // A relay may lose its upstream path while waiting for the platform's
  // shared GATT queue. Check again immediately before starting a frame.
  Future<void> sendWhileLive(String link, Packet data, bool Function() live) {
    final epoch = _epoch;
    final linkVersion = _linkVersions[link] ?? 0;
    final task = _out.then((_) async {
      if (epoch != _epoch ||
          (_linkVersions[link] ?? 0) != linkVersion ||
          !live()) {
        throw StateError('Disconnected');
      }
      if (paired) return _android!.send(link, data);
      final guest = _guests[link];
      final device = _link == link ? _devices[link] : null;
      if ((guest == null || _host == null || _hostPipe == null) &&
          (device == null || _client == null || _clientPipe == null)) {
        throw StateError('Bluetooth link is unavailable.');
      }
      if (!_payloads.containsKey(link)) {
        try {
          final maximum = guest != null
              ? await _host!.getMaximumNotifyLength(guest)
              : await _client!.getMaximumWriteLength(
                  device!,
                  type: GATTCharacteristicWriteType.withResponse,
                );
          _payloads[link] = maximum.clamp(20, _useAndroidAdapter ? 512 : 244);
        } catch (_) {
          _payloads[link] = 20;
        }
      }
      if (!live()) throw StateError('Mesh path closed.');
      for (final part in frames(data, payload: _payloads[link]!)) {
        if (epoch != _epoch || (_linkVersions[link] ?? 0) != linkVersion) {
          throw StateError('Disconnected');
        }
        final write = guest != null
            ? _host!.notifyCharacteristic(guest, _hostPipe!, value: part)
            : _client!.writeCharacteristic(
                device!,
                _clientPipe!,
                value: part,
                type: GATTCharacteristicWriteType.withResponse,
              );
        await write.timeout(const Duration(seconds: 5));
      }
    });
    _out = task.catchError((Object _) {});
    return task;
  }

  @override
  Future<void> stop() async {
    _epoch++;
    try {
      await _android?.close();
    } catch (_) {
      // Continue releasing GATT resources if Bluetooth was turned off.
    }
    _android = null;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    final host = _host;
    final client = _client;
    _host = null;
    _client = null;
    if (host != null) {
      try {
        await host.stopAdvertising();
      } catch (_) {}
      try {
        await host.removeAllServices();
      } catch (_) {}
    }
    if (client != null) {
      try {
        if (!_useAndroidAdapter) await client.stopDiscovery();
      } catch (_) {}
      if (_link != null) {
        try {
          await client
              .disconnect(_devices[_link]!)
              .timeout(const Duration(seconds: 4));
        } catch (_) {}
      }
    }
    _devices.clear();
    _signals.clear();
    _hints.clear();
    discoveryHint = null;
    _frames.clear();
    _payloads.clear();
    _guests.clear();
    _link = null;
    _hostPipe = null;
    _clientPipe = null;
    _linkVersions.clear();
    meshMode = false;
  }
}
