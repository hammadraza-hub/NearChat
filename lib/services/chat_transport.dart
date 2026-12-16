import 'dart:async';
import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:flutter/foundation.dart';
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

class BluetoothRadio implements Radio {
  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool paired = false;
  AndroidNearby? _android;
  void Function(String)? onFailure;
  static final service = UUID.fromString(
    'a4c29c83-7081-459d-8ff9-d21a1ebc5c25',
  );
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
  GATTCharacteristic? _pipe;
  String? _link;
  Future<void> _out = Future.value();
  int _epoch = 0;
  static bool get supported =>
      !kIsWeb &&
      [
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform);

  Future<void> _prepare(BluetoothLowEnergyManager manager) async {
    if (manager.state == BluetoothLowEnergyState.unknown) {
      try {
        await manager.stateChanged.first.timeout(const Duration(seconds: 3));
      } on TimeoutException {
        /* Recheck below. */
      }
    }
    if (defaultTargetPlatform == TargetPlatform.android &&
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

    void drop(String key) {
      _guests.remove(key);
      _payloads.remove(key);
      _frames.remove(key);
      lost(key);
    }

    final epoch = _epoch;
    void fail(String reason) {
      if (epoch == _epoch) onFailure?.call(reason);
    }

    if (isAndroid) {
      final android = _android = AndroidNearby();
      await android.prepare(
        paired
            ? 'paired'
            : host
            ? 'host'
            : 'scan',
      );
      if (paired) {
        await android.paired(host, onPacket, found, lost, fail);
        return;
      }
    }
    if (host) {
      final m = _host = PeripheralManager();
      await _prepare(m);
      final pipe = _pipe = GATTCharacteristic.mutable(
        uuid: channel,
        properties: [
          GATTCharacteristicProperty.write,
          GATTCharacteristicProperty.notify,
        ],
        permissions: [GATTCharacteristicPermission.write],
        descriptors: [],
      );
      await m.removeAllServices();
      await m.addService(
        GATTService(
          uuid: service,
          isPrimary: true,
          includedServices: [],
          characteristics: [pipe],
        ),
      );
      _subs.add(
        m.characteristicNotifyStateChanged.listen((e) {
          if (e.characteristic.uuid == channel && !e.state) {
            drop(e.central.uuid.toString());
          }
        }),
      );
      if (defaultTargetPlatform == TargetPlatform.android) {
        _subs.add(
          m.connectionStateChanged.listen((e) {
            if (e.state == ConnectionState.disconnected) {
              drop(e.central.uuid.toString());
            }
          }),
        );
      }
      _subs.add(
        m.characteristicWriteRequested.listen((e) async {
          final key = e.central.uuid.toString();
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
            if (_host == m) {
              decode(key, e.request.value);
            }
          } catch (_) {
            drop(key);
          }
        }),
      );
      await m
          .startAdvertising(Advertisement(serviceUUIDs: [service]))
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw StateError(
              'Bluetooth advertising did not start. Try hosting on the other phone.',
            ),
          );
    } else {
      final m = _client = CentralManager();
      await _prepare(m);
      void register(Peripheral peripheral) {
        if (_epoch != epoch || _link != null) return;
        final key = peripheral.uuid.toString();
        if (_devices.containsKey(key)) return;
        _devices[key] = peripheral;
        found(
          Peer(
            key,
            'NearChat • ${key.substring(key.length - 4).toUpperCase()}',
          ),
        );
      }

      if (!isAndroid) {
        _subs.add(m.discovered.listen((e) => register(e.peripheral)));
      }
      _subs.add(
        m.connectionStateChanged.listen((e) {
          final key = e.peripheral.uuid.toString();
          if (e.state == ConnectionState.disconnected && key == _link) {
            drop(key);
          }
        }),
      );
      _subs.add(
        m.characteristicNotified.listen((e) {
          if (e.peripheral.uuid.toString() == _link &&
              e.characteristic.uuid == channel) {
            decode(_link!, e.value);
          }
        }),
      );
      if (isAndroid) {
        await _android!.scan(service.toString(), (address) async {
          register(
            await m.getPeripheral(address).timeout(const Duration(seconds: 5)),
          );
        }, fail);
      } else {
        await m.startDiscovery(serviceUUIDs: [service]);
      }
    }
    final manager = _host ?? _client!;
    _subs.add(
      manager.stateChanged.listen((e) {
        if (e.state != BluetoothLowEnergyState.poweredOn) {
          lost('');
        }
      }),
    );
  }

  @override
  Future<void> join(String link) async {
    if (paired) return _android!.connect(link);
    final m = _client!;
    final device = _devices[link]!;
    _link = link;
    if (isAndroid) {
      await _android!.stopScan();
    } else {
      await m.stopDiscovery();
    }
    await m.connect(device);
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        await m
            .requestMTU(device, mtu: 247)
            .timeout(const Duration(seconds: 4));
      } catch (_) {
        /* Fall back to the negotiated default. */
      }
    }
    final list = await m.discoverGATT(device);
    final pipe = _pipe = list
        .firstWhere((s) => s.uuid == service)
        .characteristics
        .firstWhere((c) => c.uuid == channel);
    await m.setCharacteristicNotifyState(device, pipe, state: true);
  }

  @override
  Future<void> send(String link, Packet data) {
    final epoch = _epoch;
    final task = _out.then((_) async {
      if (epoch != _epoch) throw StateError('Disconnected');
      if (paired) return _android!.send(link, data);
      if (!_payloads.containsKey(link)) {
        try {
          final maximum = _host != null
              ? await _host!.getMaximumNotifyLength(_guests[link]!)
              : await _client!.getMaximumWriteLength(
                  _devices[link]!,
                  type: GATTCharacteristicWriteType.withResponse,
                );
          _payloads[link] = maximum.clamp(20, 244);
        } catch (_) {
          _payloads[link] = 20;
        }
      }
      for (final part in frames(data, payload: _payloads[link]!)) {
        if (epoch != _epoch) {
          throw StateError('Disconnected');
        }
        final write = _host != null
            ? _host!.notifyCharacteristic(_guests[link]!, _pipe!, value: part)
            : _client!.writeCharacteristic(
                _devices[link]!,
                _pipe!,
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
        if (!isAndroid) await client.stopDiscovery();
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
    _frames.clear();
    _payloads.clear();
    _guests.clear();
    _link = null;
    _pipe = null;
  }
}
