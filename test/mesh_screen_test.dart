import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/app.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/chat_transport.dart' show Receive;
import 'package:nearchat/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bluetooth_mesh_router_test.dart' show FakeRadio;

class NearbyRadio extends FakeRadio {
  @override
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) onLost,
  ) async {
    await super.start(host, onPacket, found, onLost);
    found(const Peer('ab', 'Bluetooth Chat • 1234'));
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets(
    'Nearby adds a contact without manual verification, then uses the actual chat composer',
    (tester) async {
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // Web Bluetooth tests use a fake clock, but WebCrypto completes on the
      // browser event loop. Give both loops time before checking the UI.
      Future<void> pumpUntil(bool Function() ready) async {
        for (var i = 0; i < 200 && !ready(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(ready(), isTrue);
      }

      Future<AppState> phone(String name, FakeRadio radio) async {
        SharedPreferences.setMockInitialValues({
          'profile.name': name,
          'bluetooth.relayAllowed': true,
          'legal.acceptedTermsVersion': 1,
        });
        final s = AppState(
          await SharedPreferences.getInstance(),
          transport: radio,
        );
        await s.load();
        return s;
      }

      final ra = NearbyRadio(), rb = FakeRadio();
      ra.peers['ab'] = rb;
      rb.peers['ab'] = ra;
      final a = await phone('Alice', ra), b = await phone('Bob', rb);
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      await b.startMesh();
      await tester.pumpWidget(NearChatApp(state: a));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New chat'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('Approve link'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Verify'), findsNothing);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.text('Chat with Bob'), findsOneWidget);
      final invite = a.pairings.invitation!;
      await b.mesh!.connect(a.identity, invite: invite.token);
      await pumpUntil(() => find.text('Open chat').evaluate().isNotEmpty);
      expect(find.text('Verify safety code'), findsNothing);
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      expect(find.text('Online'), findsOneWidget);
      expect(a.conversations.single.lastSeen, isNotNull);
      await tester.enterText(find.byType(TextField), 'from the composer');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await pumpUntil(
        () =>
            a.conversations.single.messages.last.status ==
            MessageStatus.delivered,
      );
      await tester.pumpAndSettle();
      expect(b.conversations.single.messages.single.text, 'from the composer');
      expect(
        a.conversations.single.messages.single.status,
        MessageStatus.delivered,
      );
      await tester.enterText(find.byType(TextField), 'after the link drops');
      await tester.tap(find.byTooltip('Chat details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
      expect(find.textContaining('Last seen today at'), findsOneWidget);
      expect(find.text('after the link drops'), findsOneWidget);
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(find.text('Queued'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(a.conversations.single.messages.last.status, MessageStatus.queued);
      final restored = Conversation.from(jsonDecode(a.snapshot).single as Map);
      expect(
        restored.lastSeen!.millisecondsSinceEpoch,
        a.conversations.single.lastSeen!.millisecondsSinceEpoch,
      );
      expect(b.conversations.single.messages, hasLength(1));
      final original = a.conversations.single;
      await tester.enterText(find.byType(TextField), 'keep this draft');
      await tester.tap(find.text('Connect'));
      await tester.pump();
      expect(find.text('Connecting…'), findsOneWidget);
      expect(find.text('Add'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await pumpUntil(
        () =>
            a.online(original) &&
            original.messages.last.status == MessageStatus.delivered,
      );
      expect(find.text('Disconnected'), findsNothing);
      expect(find.text('Online'), findsOneWidget);
      expect(find.text('keep this draft'), findsOneWidget);
      expect(a.conversations.single, same(original));
      expect(b.conversations.single.messages.map((m) => m.text), [
        'from the composer',
        'after the link drops',
      ]);
      // Stay in the same conversation and allow a retry if the peer is away.
      await b.stop();
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 640);
      await tester.pump();
      await tester.tap(find.text('Disconnected'));
      await tester.pump();
      expect(find.text('Connecting…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('keep this draft'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await a.stop();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(a.mesh, isNull);
      expect(find.text('Find a chat'), findsOneWidget);
      await b.stop();
    },
  );
}
