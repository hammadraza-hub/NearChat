import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/services/local_history.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/state/app_state.dart';

class Wire implements Radio {
  final String id;
  Wire(this.id);
  final endpoints = <String, Wire>{};
  late Receive receive;
  @override
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) lost,
  ) async {
    receive = onPacket;
  }

  @override
  Future<void> send(String link, Packet data) async {
    final decoder = FrameDecoder();
    for (final part in frames(data)) {
      expect(part.length, lessThanOrEqualTo(20));
      for (final decoded in decoder.add(part)) {
        endpoints[link]!.receive(id, decoded);
      }
    }
  }

  @override
  Future<void> join(String link) async {}
  @override
  Future<void> stop() async {}
}

class Memory implements History {
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  Future<void> write(String value) async {
    data = value;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('host can start a separate group after a private connection', () async {
    final prefs = await SharedPreferences.getInstance();
    final a = Wire('a'), b = Wire('b'), c = Wire('c');
    a.endpoints.addAll({'b': b, 'c': c});
    b.endpoints['a'] = a;
    c.endpoints['a'] = a;
    final host = AppState(prefs, transport: a);
    final bob = AppState(prefs, transport: b);
    final charlie = AppState(prefs, transport: c);
    await host.setName('Ali');
    await bob.setName('Bilal');
    await charlie.setName('Sara');
    await host.start(hosting: true);
    await bob.start(hosting: false);
    await bob.join('a');
    await host.answer('b', true);
    host.send(host.current!, 'private history');
    final private = host.current!;
    host.startGroupFromPrivate();
    expect(host.current!.isGroup, isTrue);
    expect(bob.current!.isGroup, isTrue);
    expect(bob.connectionNotice, contains('started a group'));
    await charlie.start(hosting: false);
    await charlie.join('a');
    expect(host.requests, contains('c'));
    await host.answer('c', true);
    expect(host.current!.members.length, 2);
    expect(charlie.current!.messages, isEmpty);
    bob.send(bob.current!, 'group message');
    expect(charlie.current!.messages.single.text, 'group message');
    expect(private.messages.single.text, 'private history');
    expect(host.current!.messages.single.text, 'group message');
    await host.stop();
    await bob.stop();
    await charlie.stop();
    for (final state in [host, bob, charlie]) {
      state.dispose();
    }
  });
  test(
    'phone chat needs approval, transfers split Urdu and emoji, relays and restores',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final book = Memory();
      final a = Wire('a'), b = Wire('b'), c = Wire('c');
      a.endpoints.addAll({'b': b, 'c': c});
      b.endpoints['a'] = a;
      c.endpoints['a'] = a;
      final host = AppState(prefs, transport: a, history: book);
      final bob = AppState(prefs, transport: b);
      final charlie = AppState(prefs, transport: c);
      await host.setName('Ali');
      await bob.setName('Bilal');
      await charlie.setName('Sara');
      await host.start(hosting: true, group: 'Dost');
      await bob.start(hosting: false);
      await bob.join('a');
      expect(bob.current, isNull);
      await b.send('a', {'t': 'msg', 'text': 'unapproved', 'id': freshId()});
      expect(host.conversations, isEmpty);
      await host.answer('b', true);
      await charlie.start(hosting: false);
      await charlie.join('a');
      await host.answer('c', true);
      expect(host.current!.members.length, 2);
      final body = 'سلام 👋\n' * 15;
      bob.send(bob.current!, body);
      expect(bob.current!.messages.single.status, MessageStatus.delivered);
      expect(charlie.current!.messages.single.text, body.trim());
      expect(charlie.current!.messages.single.author, 'Bilal');
      host.send(host.current!, 'Hello');
      expect(host.current!.messages.last.status, MessageStatus.delivered);
      await host.stop();
      await bob.stop();
      await charlie.stop();
      await Future<void>.delayed(Duration.zero);
      final restart = AppState(prefs, history: book);
      await restart.load();
      expect(restart.conversations.single.messages.first.text, body.trim());
      expect(restart.current, isNull);
      for (final state in [host, bob, charlie, restart]) {
        state.dispose();
      }
    },
  );
  test('bad or oversized frames do not poison the next packet', () {
    final d = FrameDecoder();
    expect(d.add([...List.filled(9000, 65), 10, 0xff, 10]), isEmpty);
    expect(frames({'t': 'ok'}).expand(d.add).single['t'], 'ok');
  });
}
