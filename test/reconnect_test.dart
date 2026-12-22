import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/reconnect_target.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MemoryPreferences implements SharedPreferences {
  final Map<String, Object> values = {};
  @override
  String? getString(String key) => values[key] as String?;
  @override
  int? getInt(String key) => values[key] as int?;
  @override
  bool? getBool(String key) => values[key] as bool?;
  @override
  Future<bool> setString(String key, String value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    values[key] = value;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class AutoRadio implements Radio {
  AutoRadio(this.id);
  String id;
  String? unrelatedAdvertiser;
  AutoRadio? other;
  late Receive receive;
  late void Function(String) lost;
  int joins = 0;
  final sent = <Packet>[];
  @override
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) onLost,
  ) async {
    receive = onPacket;
    lost = onLost;
    if (!host && other != null) {
      final unrelated = unrelatedAdvertiser;
      if (unrelated != null) found(Peer(unrelated, 'Bluetooth Chat'));
      found(Peer(other!.id, other!.id));
    }
  }

  @override
  Future<void> join(String link) async {
    joins++;
  }

  @override
  Future<void> send(String link, Packet data) async {
    sent.add(data);
    if (unrelatedAdvertiser != null && link == unrelatedAdvertiser) {
      receive(link, {'t': 'no'});
      return;
    }
    if (other == null) return;
    final decoder = FrameDecoder();
    for (final part in frames(data)) {
      for (final packet in decoder.add(part)) {
        other!.receive(id, packet);
      }
    }
  }

  @override
  Future<void> stop() async {}
}

class DelayedRadio extends AutoRadio {
  DelayedRadio(super.id);
  Completer<void> pendingJoin = Completer<void>();
  @override
  Future<void> join(String link) {
    joins++;
    return pendingJoin.future;
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('reconnect proof depends on both peers, roles and fresh nonces', () {
    const key =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    final first = reconnectProof(key, 'client', 'host', 'guest', 'a', 'b');
    expect(matchesProof(first, first), isTrue);
    expect(
      matchesProof(
        first,
        reconnectProof(key, 'host', 'host', 'guest', 'a', 'b'),
      ),
      isFalse,
    );
    expect(
      matchesProof(
        first,
        reconnectProof(key, 'client', 'host', 'guest', 'a', 'c'),
      ),
      isFalse,
    );
  });

  test(
    'a forged reconnect request cannot bypass approval or blocking',
    () async {
      final prefs = MemoryPreferences();
      final radio = AutoRadio('host');
      final state = AppState(prefs, transport: radio);
      const peer = Peer('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'Sara');
      final target = ReconnectTarget(
        peer: peer,
        key: List.filled(64, 'a').join(),
        host: true,
        paired: false,
        link: '',
      );
      await prefs.setString('bluetooth.reconnectTarget', target.encode());
      await state.start(hosting: true);
      radio.receive('guest', {
        't': 'reconnect',
        'id': peer.id,
        'nonce': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      });
      expect(radio.sent.last['t'], 'challenge');
      radio.receive('guest', {'t': 'reconnectProof', 'proof': 'forged'});
      expect(radio.sent.last['t'], 'no');
      expect(state.current, isNull);
      await state.blockUser(peer);
      radio.receive('guest', {
        't': 'reconnect',
        'id': peer.id,
        'nonce': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      });
      expect(radio.sent.last['t'], 'no');
      expect(state.current, isNull);
      await state.stop();
      state.dispose();
    },
  );

  testWidgets(
    'approved private chat reconnects after loss and respects a block',
    (tester) async {
      final hostRadio = AutoRadio('host');
      final guestRadio = AutoRadio('guest');
      hostRadio.other = guestRadio;
      guestRadio.other = hostRadio;
      final host = AppState(MemoryPreferences(), transport: hostRadio);
      final guest = AppState(MemoryPreferences(), transport: guestRadio);
      addTearDown(host.dispose);
      addTearDown(guest.dispose);
      await host.setName('Ali');
      await guest.setName('Sara');
      await host.start(hosting: true);
      await guest.start(hosting: false);
      await guest.join('host');
      await host.answer('guest', true);
      await tester.pump();
      expect(host.current, isNotNull);
      expect(guest.current, isNotNull);
      expect(host.reconnectTarget?.peer.id, guest.identity);
      expect(guest.reconnectTarget?.peer.id, host.identity);
      expect(host.reconnectTarget?.key, guest.reconnectTarget?.key);

      final hostChat = host.current!, guestChat = guest.current!;
      expect(hostChat.lastSeen, isNotNull);
      expect(guestChat.lastSeen, isNotNull);
      hostRadio.lost('guest');
      guestRadio.lost('host');
      await tester.pump();
      guest.send(guestChat, 'first queued text');
      guest.send(guestChat, 'second queued text');
      host.send(hostChat, 'queued reply');
      expect(guestChat.messages.last.status, MessageStatus.queued);
      expect(hostChat.messages.single.status, MessageStatus.queued);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      await tester.pump();
      expect(host.current?.members.single.id, guest.identity);
      expect(guest.current?.members.single.id, host.identity);
      expect(guestRadio.joins, 2);
      expect(guest.connectionNotice, contains('connected automatically'));
      expect(host.online(hostChat), isTrue);
      expect(guest.online(guestChat), isTrue);
      expect(hostChat.messages.where((m) => !m.isMine).map((m) => m.text), [
        'first queued text',
        'second queued text',
      ]);
      expect(guestChat.messages.last.text, 'queued reply');
      for (final message in [...guestChat.messages, ...hostChat.messages]) {
        expect(message.status, MessageStatus.delivered);
      }

      await guest.blockUser(Peer(host.identity, host.name));
      expect(guest.active, isFalse);
      await tester.pump(const Duration(minutes: 1));
      expect(guestRadio.joins, 2);
      if (host.active) await host.stop();
    },
  );

  testWidgets(
    'chat button reconnects the saved direct peer with auto retry off',
    (tester) async {
      final a = AutoRadio('host'), b = AutoRadio('guest');
      a.other = b;
      b.other = a;
      final host = AppState(MemoryPreferences(), transport: a);
      final guest = AppState(MemoryPreferences(), transport: b);
      addTearDown(host.dispose);
      addTearDown(guest.dispose);
      await host.setName('Ali');
      await guest.setName('Sara');
      await host.start(hosting: true);
      await guest.start(hosting: false);
      await guest.join('host');
      await host.answer('guest', true);
      await tester.pump();
      final first = host.current!, second = guest.current!;
      await guest.setAutoReconnect(false);
      await host.setAutoReconnect(false);
      await guest.stop();
      await host.stop();
      expect(guest.canReconnectChat(second), isTrue);
      await host.reconnectChat(first);
      await guest.reconnectChat(second);
      await tester.pump();
      expect(guest.online(second), isTrue);
      expect(host.online(first), isTrue);
      expect(guest.autoReconnectEnabled, isFalse);
      await guest.blockUser(Peer(host.identity, host.name));
      expect(guest.canReconnectChat(second), isFalse);
      await guest.reconnectChat(second);
      expect(guest.active, isFalse);
      await host.stop();
    },
  );

  testWidgets('saved peers resume when both apps reopen', (tester) async {
    final hostPrefs = MemoryPreferences();
    final guestPrefs = MemoryPreferences();
    final firstHostRadio = AutoRadio('host');
    final firstGuestRadio = AutoRadio('guest');
    firstHostRadio.other = firstGuestRadio;
    firstGuestRadio.other = firstHostRadio;
    final firstHost = AppState(hostPrefs, transport: firstHostRadio);
    final firstGuest = AppState(guestPrefs, transport: firstGuestRadio);
    await firstHost.load();
    await firstGuest.load();
    await firstHost.setName('Ali');
    await firstGuest.setName('Sara');
    await firstHost.start(hosting: true);
    await firstGuest.start(hosting: false);
    await firstGuest.join('host');
    await firstHost.answer('guest', true);
    await tester.pump();
    await firstHost.stop();
    await firstGuest.stop();
    firstHost.dispose();
    firstGuest.dispose();

    final hostRadio = AutoRadio('host');
    final guestRadio = AutoRadio('guest');
    hostRadio.other = guestRadio;
    guestRadio.other = hostRadio;
    final host = AppState(hostPrefs, transport: hostRadio);
    final guest = AppState(guestPrefs, transport: guestRadio);
    addTearDown(host.dispose);
    addTearDown(guest.dispose);
    host.beginAutoReconnect();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    guest.beginAutoReconnect();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    await tester.pump();
    expect(host.current?.members.single.id, guest.identity);
    expect(guest.current?.members.single.id, host.identity);
    expect(guestRadio.joins, 1);
    await guest.setAutoReconnect(false);
    hostRadio.lost('guest');
    guestRadio.lost('host');
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    expect(guestRadio.joins, 1);
    if (host.active) await host.stop();
  });

  testWidgets(
    'rotated BLE address reconnects to the verified contact after an unrelated advertiser',
    (tester) async {
      final a = AutoRadio('old-address'), b = AutoRadio('guest');
      a.other = b;
      b.other = a;
      final host = AppState(MemoryPreferences(), transport: a);
      final guest = AppState(MemoryPreferences(), transport: b);
      addTearDown(host.dispose);
      addTearDown(guest.dispose);
      await host.setName('Ali');
      await guest.setName('Sara');
      await host.start(hosting: true);
      await guest.start(hosting: false);
      await guest.join(a.id);
      await host.answer(b.id, true);
      await tester.pump();
      final chat = guest.current!;
      final savedKey = guest.reconnectTarget!.key;
      a.lost(b.id);
      b.lost(a.id);
      a.id = 'new-address';
      b.unrelatedAdvertiser = 'other-phone';
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 2));
      expect(guest.current, isNull);
      expect(guest.reconnectTarget!.link, 'old-address');
      expect(b.sent.last.containsKey('id'), isFalse);
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(guest.current, same(chat));
      expect(guest.reconnectTarget!.link, 'new-address');
      expect(guest.reconnectTarget!.key, savedKey);
      expect(b.joins, 3);
      await host.stop();
      await guest.stop();
    },
  );

  testWidgets('a disconnect during connection still schedules a retry', (
    tester,
  ) async {
    final prefs = MemoryPreferences();
    final radio = DelayedRadio('guest');
    radio.other = AutoRadio('host');
    final state = AppState(prefs, transport: radio);
    const peer = Peer('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'Ali');
    await prefs.setString(
      'bluetooth.reconnectTarget',
      ReconnectTarget(
        peer: peer,
        key: List.filled(64, 'a').join(),
        host: false,
        paired: false,
        link: 'host',
      ).encode(),
    );
    state.beginAutoReconnect();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(radio.joins, 1);
    radio.lost('host');
    await tester.pump();
    final previous = radio.pendingJoin;
    radio.pendingJoin = Completer<void>();
    previous.completeError(StateError('Disconnected'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 2)); // Collect nearby candidates.
    await tester.pump();
    expect(radio.joins, 2);
    await state.stop();
    radio.pendingJoin.completeError(StateError('Cancelled'));
    await tester.pump();
    state.dispose();
  });
}
