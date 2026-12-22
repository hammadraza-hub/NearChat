import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nearchat/services/pairings.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/domain/media.dart';
import 'package:nearchat/services/chat_transport.dart'
    show Receive, LinkSignalSource;
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'bluetooth_mesh_router_test.dart' show FakeRadio;
import 'offline_test.dart' show Memory;
import 'receipts_test.dart' show MemoryVault;

class _Radio extends FakeRadio implements LinkSignalSource {
  final signals = <String, int>{};
  int failJoins = 0, attempts = 0;
  @override
  int? signalFor(String link) => signals[link];
  @override
  Future<void> join(String link) async {
    attempts++;
    if (failJoins > 0) {
      failJoins--;
      throw StateError('Temporarily out of range');
    }
    await super.join(link);
  }

  late void Function(Peer peer) advertise;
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

  bool pause = false;
  final held = <(String, Packet)>[];
  @override
  Future<void> send(String link, Packet packet) async {
    if (pause && packet['t'] == 'mesh') {
      held.add((link, packet));
      return;
    }
    await super.send(link, packet);
  }

  Future<void> release() async {
    pause = false;
    final buffer = held.toList();
    held.clear();
    for (final (link, packet) in buffer) {
      await super.send(link, packet);
    }
  }
}

Future<void> until(bool Function() condition, {String? reason}) async {
  for (var i = 0; i < 1000 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: reason);
}

Future<void> pair(AppState a, AppState b) async {
  final invite = b.pairings.invitation = ChatInvite(onlyPeer: a.identity);
  await a.mesh!.connect(b.identity, invite: invite.token);
  await until(
    () => a.mesh!.verified(b.identity) && b.mesh!.verified(a.identity),
    reason: 'One scan should establish both private endpoints',
  );
  expect(b.pairings.invitation, isNull);
  expect(a.pairings.saved(b.identity), isNotNull);
  expect(a.pairings.saved(b.identity), b.pairings.saved(a.identity));
  expect(a.pairings.saved(b.identity), isNot(invite.token));
}

Future<void> link(AppState a, AppState b, String id) async {
  await a.mesh!.join(id);
  expect(a.mesh!.requests, isEmpty);
  expect(b.mesh!.requests, isEmpty);
  await until(
    () =>
        a.mesh!.paths.containsKey(b.identity) &&
        b.mesh!.paths.containsKey(a.identity),
  );
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState a, b, c;
  late _Radio ra, rb, rc;
  late Memory history;
  late MemoryVault vault;

  setUp(() async {
    ra = _Radio();
    rb = _Radio();
    rc = _Radio();
    ra.peers['ab'] = rb;
    rb.peers['ab'] = ra;
    rb.peers['bc'] = rc;
    rc.peers['bc'] = rb;
    history = Memory();
    vault = MemoryVault();
    Future<AppState> phone(String name, FakeRadio radio) async {
      SharedPreferences.setMockInitialValues({
        'profile.name': name,
        'bluetooth.relayAllowed': true,
        'legal.acceptedTermsVersion': 1,
      });
      final app = AppState(
        await SharedPreferences.getInstance(),
        transport: radio,
        mediaVault: name == 'Carol' ? vault : MemoryVault(),
        history: name == 'Carol' ? history : Memory(),
      );
      await app.load();
      await app.startMesh();
      return app;
    }

    a = await phone('Alice', ra);
    b = await phone('Bob', rb);
    c = await phone('Carol', rc);
    ra.advertise(const Peer('ab', 'Nearby phone'));
    rb.advertise(const Peer('bc', 'Nearby phone'));
    await until(
      () =>
          a.mesh!.paths[c.identity] != null &&
          c.mesh!.paths[a.identity] != null,
      reason: 'Both endpoints must discover the route through the relay',
    );
    expect(a.mesh!.paths[c.identity]!.hops, [b.identity, c.identity]);
    await pair(a, c);
  });

  tearDown(() async {
    for (final app in [a, b, c]) {
      if (app.active) await app.stop();
      app.dispose();
    }
  });

  test(
    'one phone restarting reconnects to a running partner without a new QR',
    () async {
      final chat = a.privateChatFor(c.identity)!;
      await c.stop();
      await until(() => !a.online(chat));
      a.send(chat, 'after one restart');
      await c.startMesh();
      await link(c, b, 'bc');
      await until(() => chat.messages.single.status == MessageStatus.delivered);
      expect(c.conversations.single.messages.single.text, 'after one restart');
      expect(b.conversations, isEmpty);
    },
  );

  test(
    'two simultaneous private chats stay separate across direct and relayed links',
    () async {
      await pair(a, b);
      final ab = a.privateChatFor(b.identity)!;
      final ac = a.privateChatFor(c.identity)!;
      expect(a.online(ab) && a.online(ac), isTrue);
      expect(a.pairings.saved(b.identity), isNot(a.pairings.saved(c.identity)));
      a.send(ab, 'only Bob');
      a.send(ac, 'only Carol');
      await until(
        () => [
          ab,
          ac,
        ].every((c) => c.messages.single.status == MessageStatus.delivered),
      );
      expect(b.conversations.single.messages.single.text, 'only Bob');
      expect(c.conversations.single.messages.single.text, 'only Carol');
      b.send(b.conversations.single, 'Bob reply');
      c.send(c.conversations.single, 'Carol reply');
      await until(() => ab.messages.length == 2 && ac.messages.length == 2);
      expect(ab.messages.last.text, 'Bob reply');
      expect(ac.messages.last.text, 'Carol reply');
      rb.lost('bc');
      rc.lost('bc');
      await until(() => !a.online(ac));
      expect(a.online(ab), isTrue);
      final activeMesh = a.mesh;
      expect(a.canReconnectChat(ac), isTrue);
      expect(a.canReconnectChat(ab), isFalse);
      await a.reconnectChat(ac);
      expect(a.mesh, same(activeMesh));
      expect(a.online(ab), isTrue);
      a.send(ab, 'still connected');
      await until(() => ab.messages.last.status == MessageStatus.delivered);
      expect(b.conversations.single.messages.last.text, 'still connected');
      expect(c.conversations.single.messages.length, 2);
    },
  );

  test('weak direct link keeps a healthier two-hop route', () async {
    ra.peers['ac'] = rc;
    rc.peers['ac'] = ra;
    ra.signals['ac'] = -96;
    rc.signals['ac'] = -96;
    await link(c, a, 'ac');
    final chat = a.privateChatFor(c.identity)!;
    expect(a.mesh!.paths[c.identity]!.hops, [b.identity, c.identity]);
    a.send(chat, 'via the stable relay');
    await until(() => chat.messages.single.status == MessageStatus.delivered);
    expect(c.conversations.single.messages.single.text, 'via the stable relay');
  });

  test(
    'failed relay reconnect retries automatically and drains text once',
    () async {
      final before = rb.attempts;
      rb.failJoins = 1;
      rb.lost('bc');
      rc.lost('bc');
      final chat = a.privateChatFor(c.identity)!;
      await until(() => !a.online(chat));
      a.send(chat, 'deliver after automatic retry');
      expect(chat.messages.single.status, MessageStatus.queued);
      await until(() => rb.attempts > before);
      expect(chat.messages.single.status, MessageStatus.queued);
      await until(() => chat.messages.single.status == MessageStatus.delivered);
      expect(rb.attempts, before + 2);
      expect(c.conversations.single.messages.length, 1);
      expect(b.conversations, isEmpty);
    },
  );

  test(
    'the same private chat moves from a direct link to a relay and drains queued text',
    () async {
      ra.peers['ac'] = rc;
      rc.peers['ac'] = ra;
      await link(c, a, 'ac');
      final chat = a.privateChatFor(c.identity)!;
      await until(
        () => a.mesh!.paths[c.identity]?.hops.length == 1 && a.online(chat),
      );
      rb.lost('bc');
      rc.lost('bc');
      ra.lost('ac');
      rc.lost('ac');
      await until(() => !a.online(chat));
      a.send(chat, 'when the route returns');
      expect(chat.messages.single.status, MessageStatus.queued);
      await link(b, c, 'bc');
      await until(() => chat.messages.single.status == MessageStatus.delivered);
      expect(a.mesh!.paths[c.identity]!.hops, [b.identity, c.identity]);
      expect(a.conversations.single, same(chat));
      expect(
        c.conversations.single.messages.single.text,
        'when the route returns',
      );
      expect(b.conversations, isEmpty);
    },
  );

  test(
    'text sent after a full disconnect survives restart and delivers automatically with saved contacts',
    () async {
      final chat = c.conversations.single;
      await c.stop();
      c.send(chat, 'saved offline');
      c.send(chat, 'also saved offline');
      await until(() => history.data?.contains('also saved offline') == true);
      final prefs = c.preferences;
      c.dispose();
      c = AppState(prefs, transport: rc, history: history, mediaVault: vault);
      await c.load();
      final restored = c.conversations.single;
      expect(
        restored.messages.map((m) => m.status),
        everyElement(MessageStatus.queued),
      );
      await a.stop();
      await b.stop();
      await a.startMesh();
      await b.startMesh();
      await c.startMesh();
      await link(a, b, 'ab');
      await link(b, c, 'bc');
      await until(() => a.mesh!.paths.containsKey(c.identity));
      // No contact QR is needed after restart.
      await until(
        () =>
            restored.messages.every((m) => m.status == MessageStatus.delivered),
      );
      expect(a.conversations.single.messages.map((m) => m.text), [
        'saved offline',
        'also saved offline',
      ]);
      expect(b.conversations, isEmpty);
    },
  );

  test(
    'AppState sends private chat and media through a relay, waits for actual receipts and restores history',
    () async {
      final from = a.conversations.single, to = c.conversations.single;
      expect(a.online(from), isTrue);
      rc.pause = true;
      a.send(from, 'hello دنیا');
      await until(
        () =>
            to.messages.isNotEmpty &&
            from.messages.single.status == MessageStatus.sent,
      );
      expect(to.messages.single.text, 'hello دنیا');
      expect(b.conversations, isEmpty);
      expect(rb.observed.join(), isNot(contains('hello دنیا')));
      expect(rb.observed.join(), isNot(contains('chatText')));
      await rc.release();
      await until(() => from.messages.single.status == MessageStatus.delivered);
      c.markRead(to, to.messages.single);
      await until(
        () =>
            from.messages.single.status == MessageStatus.read &&
            !to.messages.single.reportDue,
      );
      final bytes = Uint8List.fromList([
        255,
        216,
        255,
        ...List.filled(19000, 42),
        255,
        217,
      ]);
      final photo = Attachment.describe(photoMime, bytes);
      await a.sendMedia(from, photo, bytes);
      await until(() => from.messages.last.status == MessageStatus.delivered);
      expect(vault.files[photo.digest], bytes);
      expect(to.unread, 1);
      expect(b.conversations, isEmpty);
      expect(
        rb.observed.join(),
        isNot(contains(base64Encode(bytes.sublist(0, 2048)))),
      );
      await c.stop();
      await until(() => !a.online(from));
      a.send(from, 'offline');
      expect(from.messages.last.status, MessageStatus.queued);
      final restored = AppState(
        c.preferences,
        transport: _Radio(),
        history: history,
        mediaVault: vault,
      );
      await restored.load();
      expect(restored.conversations.single.mesh, isTrue);
      expect(
        restored.conversations.single.messages.last.attachment!.digest,
        photo.digest,
      );
      expect(restored.online(restored.conversations.single), isFalse);
      restored.dispose();
      expect(a.mesh!.paths.containsKey(b.identity), isTrue);
    },
  );

  test(
    'group consent gates sending and every actual reader counts for text and voice',
    () async {
      await pair(a, b);
      await pair(b, c);
      final group = a.createMeshGroup('Trip', {b.identity, c.identity});
      await until(() => b.meshInvites.isNotEmpty && c.meshInvites.isNotEmpty);
      expect(() => a.send(group, 'not yet'), throwsStateError);
      b.answerInvite(b.meshInvites.single, true);
      expect(a.online(group), isFalse);
      c.answerInvite(c.meshInvites.single, true);
      final gb = b.conversations.firstWhere((x) => x.isGroup),
          gc = c.conversations.firstWhere((x) => x.isGroup);
      await until(() => a.online(group) && b.online(gb) && c.online(gc));
      a.send(group, 'group hello');
      await until(
        () => group.messages.single.status == MessageStatus.delivered,
      );
      expect(group.messages.single.confirmed, {b.identity, c.identity});
      b.markRead(gb, gb.messages.single);
      await until(() => group.messages.single.readers.contains(b.identity));
      expect(group.messages.single.status, MessageStatus.delivered);
      c.markRead(gc, gc.messages.single);
      await until(() => group.messages.single.status == MessageStatus.read);
      final bytes = Uint8List.fromList([
        0,
        0,
        0,
        20,
        ...'ftyp'.codeUnits,
        ...List.filled(12340, 45),
      ]);
      await c.sendMedia(
        gc,
        Attachment.describe(voiceMime, bytes, seconds: 5),
        bytes,
      );
      await until(() => gc.messages.last.status == MessageStatus.delivered);
      expect(group.messages.last.sourceId, c.identity);
      expect(gb.messages.last.attachment!.seconds, 5);
      a.markRead(group, group.messages.last);
      b.markRead(gb, gb.messages.last);
      await until(() => gc.messages.last.status == MessageStatus.read);
      expect([a.error, b.error, c.error], everyElement(isNull));
    },
  );

  test(
    'mid-file route loss fails immediately, resumes the verified session, retry does not duplicate',
    () async {
      final from = a.conversations.single;
      rc.pause = true;
      final bytes = Uint8List.fromList([
        255,
        216,
        255,
        ...List.filled(15000, 3),
        255,
        217,
      ]);
      await a.sendMedia(from, Attachment.describe(photoMime, bytes), bytes);
      await until(() => rc.held.isNotEmpty);
      rb.lost('bc');
      rc.lost('bc');
      await until(() => from.messages.single.status == MessageStatus.failed);
      expect(vault.files, isEmpty);
      expect(c.conversations.single.messages, isEmpty);
      expect(a.mesh!.verified(c.identity), isFalse);
      rc.held.clear();
      rc.pause = false;
      await link(b, c, 'bc');
      await until(() => a.mesh!.paths.containsKey(c.identity));
      await until(() => a.online(from) && c.online(c.conversations.single));
      expect(c.conversations.single.messages, isEmpty);
      a.send(from, 'Photo', retry: from.messages.single);
      await until(() => from.messages.single.status == MessageStatus.delivered);
      expect(c.conversations.single.messages, hasLength(1));
      await a.blockUser(a.mesh!.paths[c.identity]!.peer);
      expect(a.active, isFalse);
      expect(() => a.send(from, 'blocked'), throwsStateError);
    },
  );
}
