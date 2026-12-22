import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/services/contact_qr.dart';
import 'package:nearchat/services/qr_connection.dart';
import 'package:nearchat/state/app_state.dart';
import 'bluetooth_mesh_router_test.dart' show FakeRadio;
import 'reconnect_test.dart' show MemoryPreferences;
import 'live_mesh_chat_test.dart' show until;

class HintRadio extends FakeRadio implements PeerHintSource {
  final hints = <String, String>{};
  final joins = <String>[];
  late void Function(Peer) advertise;
  @override
  String? hintFor(String link) => hints[link];
  @override
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) onLost,
  ) async {
    advertise = found;
    await super.start(host, onPacket, found, onLost);
  }

  @override
  Future<void> join(String link) async {
    joins.add(link);
    await super.join(link);
  }
}

Future<AppState> phone(String name, FakeRadio radio) async {
  final prefs = MemoryPreferences();
  await prefs.setString('profile.name', name);
  await prefs.setBool('bluetooth.relayAllowed', true);
  final state = AppState(prefs, transport: radio);
  await state.load();
  await state.startMesh();
  return state;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a saved contact QR with a stale hint connects through a relay',
    () async {
      final ra = FakeRadio(), rb = FakeRadio(), rc = FakeRadio();
      ra.peers['ab'] = rb;
      rb.peers['ab'] = ra;
      rb.peers['bc'] = rc;
      rc.peers['bc'] = rb;
      final a = await phone('Alice', ra),
          b = await phone('Bob', rb),
          c = await phone('Carol', rc);
      final connection = QrConnection(
        a,
        ContactQr(id: c.identity, name: c.name, hint: 'ffffffffffffffff'),
      );
      addTearDown(() async {
        connection.dispose();
        for (final app in [a, b, c]) {
          await app.stop();
          app.dispose();
        }
      });
      await a.mesh!.join('ab');
      await b.mesh!.join('bc');
      await until(() => a.mesh!.paths.containsKey(c.identity));
      await connection.start();
      await until(
        () =>
            connection.stage == QrConnectionStage.verify &&
            c.mesh!.codes.containsKey(a.identity),
      );
      final first = a.mesh!.codes[c.identity]!,
          second = c.mesh!.codes[a.identity]!;
      a.mesh!.confirm(c.identity, first, second.safetyCode);
      c.mesh!.confirm(a.identity, second, first.safetyCode);
      await until(() => connection.stage == QrConnectionStage.connected);
      expect(a.mesh!.paths[c.identity]!.hops.length, 2);
      a.send(connection.chat!, 'QR over relay');
      await until(
        () =>
            connection.chat!.messages.single.status == MessageStatus.delivered,
      );
      expect(c.conversations.single.messages.single.text, 'QR over relay');
      expect(b.conversations, isEmpty);
    },
  );
  test(
    'scanned hint prioritizes the intended phone but still waits for both confirmations; reconnect drains text',
    () async {
      final ra = HintRadio(), rb = FakeRadio(), rc = FakeRadio();
      final a = await phone('Alice', ra),
          b = await phone('Same name', rb),
          c = await phone('Same name', rc);
      ra.peers.addAll({'other': rc, 'target': rb});
      rb.peers['target'] = ra;
      rc.peers['other'] = ra;
      ra.hints['target'] = '1234567890abcdef';
      final connection = QrConnection(
        a,
        ContactQr(id: b.identity, name: b.name, hint: '1234567890abcdef'),
      );
      addTearDown(() async {
        connection.dispose();
        for (final app in [a, b, c]) {
          await app.stop();
          app.dispose();
        }
      });
      await connection.start();
      ra.advertise(const Peer('other', 'Nearby'));
      ra.advertise(const Peer('target', 'Nearby'));
      await until(() => connection.stage == QrConnectionStage.verify);
      expect(ra.joins.first, 'target');
      expect(a.mesh!.verified(b.identity), isFalse);
      expect(a.privateChatFor(c.identity), isNull);
      final first = a.mesh!.codes[b.identity]!,
          second = b.mesh!.codes[a.identity]!;
      a.mesh!.confirm(b.identity, first, second.safetyCode);
      expect(connection.stage, isNot(QrConnectionStage.connected));
      b.mesh!.confirm(a.identity, second, first.safetyCode);
      await until(() => connection.stage == QrConnectionStage.connected);
      final chat = connection.chat!;
      a.send(chat, 'QR selected the right user');
      await until(() => chat.messages.single.status == MessageStatus.delivered);
      expect(c.conversations, isEmpty);
      ra.lost('target');
      rb.lost('target');
      await until(() => !a.online(chat));
      a.send(chat, 'after reconnect');
      expect(chat.messages.last.status, MessageStatus.queued);
      // The unrelated phone has gone away; recovery should find the saved route.
      ra.peers.remove('other');
      await until(() => chat.messages.last.status == MessageStatus.delivered);
      expect(b.conversations.single.messages.length, 2);
    },
  );
  test(
    'self, blocked and absent contacts fail without approving or stopping the relay',
    () async {
      final a = await phone('Alice', HintRadio());
      addTearDown(() async {
        await a.stop();
        a.dispose();
      });
      final own = QrConnection(a, ContactQr(id: a.identity, name: a.name));
      await own.start();
      expect(own.error, contains('own QR'));
      own.dispose();
      const otherId = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      await a.blockUser(const Peer(otherId, 'Bob'));
      final blocked = QrConnection(a, ContactQr(id: otherId, name: 'Bob'));
      await blocked.start();
      expect(blocked.error, contains('Unblock'));
      blocked.dispose();
      final missing = QrConnection(
        a,
        ContactQr(id: 'cccccccccccccccccccccccccccccccc', name: 'Carol'),
        timeout: const Duration(milliseconds: 20),
      );
      await missing.start();
      await until(() => missing.stage == QrConnectionStage.failed);
      expect(a.active, isTrue);
      expect(a.conversations, isEmpty);
      missing.dispose();
    },
  );
}
