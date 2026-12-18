import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/domain/media.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/chat_transport.dart' show Receive;
import 'package:nearchat/services/media_vault.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/message_ticks.dart';
import 'package:nearchat/ui/screens.dart';
import 'offline_test.dart' show Memory, Wire;

class MemoryVault implements MediaVault {
  final files = <String, Uint8List>{};

  @override
  Future<void> put(Attachment asset, Uint8List data) async {
    files[asset.digest] = Uint8List.fromList(data);
  }

  @override
  Future<Uint8List> read(Attachment asset) async => files[asset.digest]!;

  @override
  Future<void> remove(Attachment asset) async {
    files.remove(asset.digest);
  }
}

class HoldAck extends Wire {
  HoldAck(super.id);
  final held = <Packet>[];
  bool hold = false;
  @override
  Future<void> send(String link, Packet data) async {
    if (hold && data['t'] == 'ack') {
      held.add(data);
      return;
    }
    await super.send(link, data);
  }
}

class MediaWire extends Wire {
  MediaWire(super.id);
  @override
  Future<void> send(String link, Packet data) async {
    final decoder = FrameDecoder();
    for (final part in frames(data)) {
      for (final decoded in decoder.add(part)) {
        endpoints[link]!.receive(id, decoded);
      }
    }
  }
}

class HoldingMediaWire extends MediaWire {
  HoldingMediaWire(super.id);
  bool hold = false;

  @override
  Future<void> send(String link, Packet data) async {
    if (hold && data['t'] == 'ack') return;
    await super.send(link, data);
  }
}

class HostWithLostReceipt extends Wire {
  HostWithLostReceipt(super.id);
  late void Function(String) lost;
  bool dropDelivery = true;

  @override
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) onLost,
  ) async {
    lost = onLost;
    await super.start(host, onPacket, found, onLost);
  }

  @override
  Future<void> send(String link, Packet data) async {
    if (dropDelivery && link == 'b' && data['t'] == 'allDelivered') return;
    await super.send(link, data);
  }
}

class Pair {
  final a = Wire('a'), b = HoldAck('b'), c = HoldAck('c');
  late AppState host, bob, guest;
  final book = Memory();
  Future<void> open({bool group = false}) async {
    final prefs = await SharedPreferences.getInstance();
    host = AppState(prefs, transport: a, history: book);
    bob = AppState(prefs, transport: b);
    guest = AppState(prefs, transport: c);
    a.endpoints.addAll({'b': b, 'c': c});
    b.endpoints['a'] = a;
    c.endpoints['a'] = a;
    await host.setName('Ali');
    await bob.setName('Bilal');
    await guest.setName('Sara');
    await connect(group);
  }

  Future<void> connect(bool group) async {
    await host.start(hosting: true, group: group ? 'Trip' : null);
    await bob.start(hosting: false);
    await bob.join('a');
    await host.answer('b', true);
    if (group) {
      await guest.start(hosting: false);
      await guest.join('a');
      await host.answer('c', true);
    }
  }

  void close() {
    for (final state in [host, bob, guest]) {
      state.dispose();
    }
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'sent, delivered and read are independent, durable, and monotonic',
    () async {
      final p = Pair();
      await p.open();
      addTearDown(p.close);
      p.b.hold = true;
      p.host.send(p.host.current!, 'Hello');
      final mine = p.host.current!.messages.single;
      await Future<void>.delayed(Duration.zero);
      expect(mine.status, MessageStatus.sent);
      p.b.hold = false;
      await p.b.send('a', p.b.held.single);
      expect(mine.status, MessageStatus.delivered);
      expect(p.bob.current!.unread, 1);
      p.bob.markRead(p.bob.current!, p.bob.current!.messages.single);
      expect(mine.status, MessageStatus.read);
      expect(p.bob.current!.unread, 0);
      await p.b.send('a', p.b.held.single);
      expect(mine.status, MessageStatus.read);
      await Future<void>.delayed(Duration.zero);
      final restored = AppState(
        await SharedPreferences.getInstance(),
        history: p.book,
      );
      await restored.load();
      expect(
        restored.conversations.single.messages.single.status,
        MessageStatus.read,
      );
      restored.dispose();
    },
  );
  test('offline reads wait for the same peer to reconnect', () async {
    final p = Pair();
    await p.open();
    addTearDown(p.close);
    p.host.send(p.host.current!, 'Hello');
    final mine = p.host.current!.messages.single;
    final other = p.bob.current!;
    await p.host.stop();
    await p.bob.stop();
    p.bob.markRead(other, other.messages.single);
    expect(mine.status, MessageStatus.delivered);
    expect(other.messages.single.reportDue, isTrue);
    await p.connect(false);
    expect(mine.status, MessageStatus.read);
    expect(other.messages.single.reportDue, isFalse);
  });
  test(
    'group waits for every recipient, including the host of a relay',
    () async {
      final p = Pair();
      await p.open(group: true);
      addTearDown(p.close);
      p.c.hold = true;
      p.bob.send(p.bob.current!, 'Group from guest');
      final mine = p.bob.current!.messages.single;
      expect(mine.status, MessageStatus.receivedByHost);
      p.c.hold = false;
      await p.c.send('a', p.c.held.single);
      expect(mine.status, MessageStatus.delivered);
      p.guest.markRead(p.guest.current!, p.guest.current!.messages.single);
      expect(mine.status, MessageStatus.delivered);
      p.host.markRead(p.host.current!, p.host.current!.messages.single);
      expect(mine.status, MessageStatus.read);
      p.host.send(p.host.current!, 'Group from host');
      final fromHost = p.host.current!.messages.last;
      p.bob.markRead(p.bob.current!, p.bob.current!.messages.last);
      await p.b.send('a', {'t': 'read', 'id': fromHost.id});
      expect(fromHost.status, MessageStatus.delivered);
      p.guest.markRead(p.guest.current!, p.guest.current!.messages.last);
      expect(fromHost.status, MessageStatus.read);
    },
  );
  testWidgets('group retry relays only to original missing recipients', (
    t,
  ) async {
    final p = Pair();
    await p.open(group: true);
    addTearDown(p.close);
    p.c.hold = true;
    p.bob.send(p.bob.current!, 'Please retry');
    final message = p.bob.current!.messages.single;
    await t.pump();
    expect(message.status, MessageStatus.receivedByHost);
    expect(p.guest.current!.messages, hasLength(1));

    final lateRadio = Wire('d');
    p.a.endpoints['d'] = lateRadio;
    lateRadio.endpoints['a'] = p.a;
    final late = AppState(
      await SharedPreferences.getInstance(),
      transport: lateRadio,
    );
    addTearDown(late.dispose);
    await late.setName('Dua');
    await late.start(hosting: false);
    await late.join('a');
    await p.host.answer('d', true);
    expect(late.current!.messages, isEmpty);

    await t.pump(const Duration(seconds: 46));
    expect(message.status, MessageStatus.failed);
    p.c.hold = false;
    p.bob.send(p.bob.current!, message.text, retry: message);
    await t.pump();
    expect(message.status, MessageStatus.delivered);
    expect(p.guest.current!.messages, hasLength(1));
    expect(late.current!.messages, isEmpty);
  });

  testWidgets(
    'group voice retry completes after a recipient acknowledgement is lost',
    (t) async {
      final prefs = await SharedPreferences.getInstance();
      final a = MediaWire('a'),
          b = MediaWire('b'),
          c = HoldingMediaWire('c')..hold = true;
      a.endpoints.addAll({'b': b, 'c': c});
      b.endpoints['a'] = a;
      c.endpoints['a'] = a;
      final host = AppState(prefs, transport: a, mediaVault: MemoryVault());
      final sender = AppState(prefs, transport: b, mediaVault: MemoryVault());
      final other = AppState(prefs, transport: c, mediaVault: MemoryVault());
      addTearDown(host.dispose);
      addTearDown(sender.dispose);
      addTearDown(other.dispose);
      await host.setName('Host');
      await sender.setName('Sender');
      await other.setName('Other');
      await host.start(hosting: true, group: 'Friends');
      await sender.start(hosting: false);
      await sender.join('a');
      await host.answer('b', true);
      await other.start(hosting: false);
      await other.join('a');
      await host.answer('c', true);
      final bytes = Uint8List(100)..setAll(4, ascii.encode('ftypM4A '));
      final audio = Attachment.describe(voiceMime, bytes, seconds: 2);
      await sender.sendMedia(sender.current!, audio, bytes);
      await t.pump();
      final message = sender.current!.messages.single;
      expect(message.status, MessageStatus.receivedByHost);
      expect(other.current!.messages, hasLength(1));
      await t.pump(const Duration(seconds: 46));
      expect(message.status, MessageStatus.failed);
      c.hold = false;
      sender.send(sender.current!, message.text, retry: message);
      await t.pump();
      expect(message.status, MessageStatus.delivered);
      expect(other.current!.messages, hasLength(1));
      expect(await other.vault.read(audio), bytes);
    },
  );

  test(
    'a group message awaiting final delivery becomes retryable on restart',
    () {
      final message = ChatMessage(
        id: freshId(),
        text: 'Pending group delivery',
        isMine: true,
        sentAt: DateTime.now(),
        status: MessageStatus.receivedByHost,
      );
      final restored = ChatMessage.from(message.toJson());
      expect(restored.status, MessageStatus.failed);
    },
  );
  test(
    'group delivery confirmation is resent when the sender rejoins',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final a = HostWithLostReceipt('a'), b = Wire('b'), c = Wire('c');
      a.endpoints.addAll({'b': b, 'c': c});
      b.endpoints['a'] = a;
      c.endpoints['a'] = a;
      final host = AppState(prefs, transport: a);
      final sender = AppState(prefs, transport: b);
      final other = AppState(prefs, transport: c);
      addTearDown(host.dispose);
      addTearDown(sender.dispose);
      addTearDown(other.dispose);
      await host.setName('Host');
      await sender.setName('Sender');
      await other.setName('Other');
      await host.start(hosting: true, group: 'Friends');
      await sender.start(hosting: false);
      await sender.join('a');
      await host.answer('b', true);
      await other.start(hosting: false);
      await other.join('a');
      await host.answer('c', true);
      sender.send(sender.current!, 'Delivered to the group');
      final message = sender.current!.messages.single;
      expect(message.status, MessageStatus.receivedByHost);
      expect(other.current!.messages, hasLength(1));
      await sender.stop();
      a.lost('b');
      expect(message.status, MessageStatus.failed);
      a.dropDelivery = false;
      await sender.start(hosting: false);
      await sender.join('a');
      await host.answer('b', true);
      expect(message.status, MessageStatus.delivered);
      expect(sender.current!.messages, hasLength(1));
    },
  );
  testWidgets('only foreground and visible bubbles report reads', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final p = Pair();
    await p.open();
    final chat = p.host.current!;
    for (int i = 0; i < 24; i++) {
      p.host.send(chat, 'Message $i');
    }
    await t.pumpWidget(
      MaterialApp(
        home: ChatScreen(state: p.bob, chat: p.bob.current!),
      ),
    );
    await t.pumpAndSettle();
    expect(chat.messages.first.status, MessageStatus.delivered);
    expect(
      chat.messages.last.status,
      MessageStatus.read,
      reason:
          'lifecycle ${t.binding.lifecycleState}, unread ${p.bob.current!.unread}, visible ${find.byType(ReadOnScreen).evaluate().length}',
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    p.host.send(chat, 'Behind');
    await t.pump();
    expect(chat.messages.last.status, MessageStatus.delivered);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(chat.messages.last.status, MessageStatus.read);
    await t.tap(find.byTooltip('Chat details'));
    await t.pumpAndSettle();
    p.host.send(chat, 'Covered');
    await t.pumpAndSettle();
    expect(chat.messages.last.status, MessageStatus.delivered);
    await t.tapAt(const Offset(12, 10));
    await t.pumpAndSettle();
    expect(chat.messages.last.status, MessageStatus.read);
    await t.pumpWidget(const SizedBox());
    p.close();
  });
  testWidgets('sent uses one tick, delivered two grey and read two blue', (
    t,
  ) async {
    final m = ChatMessage(
      id: freshId(),
      text: 'Test',
      isMine: true,
      sentAt: DateTime.now(),
    );
    Future<Icon> show(MessageStatus status) async {
      m.status = status;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MessageTicks(message: m)),
        ),
      );
      return t.widget<Icon>(find.byType(Icon));
    }

    final sent = await show(MessageStatus.sent);
    final delivered = await show(MessageStatus.delivered);
    final seen = await show(MessageStatus.read);
    expect(sent.icon, Icons.done_rounded);
    expect(delivered.icon, Icons.done_all_rounded);
    expect(sent.color, delivered.color);
    expect(seen.icon, Icons.done_all_rounded);
    expect(seen.color, const Color(0xFF0075CB));
  });
}
