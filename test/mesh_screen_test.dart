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
  testWidgets(
    'Nearby links and verifies a phone, then uses the actual chat composer',
    (tester) async {
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<AppState> phone(String name, FakeRadio radio) async {
        SharedPreferences.setMockInitialValues({
          'profile.name': name,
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
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Mesh chat'));
      await tester.tap(find.text('Mesh chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.ensureVisible(find.text('Link'));
      await tester.tap(find.text('Link'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Approve link'));
      await tester.pump();
      b.mesh!.answer('ab', true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      if (find.text('Code').evaluate().isNotEmpty) {
        await tester.tap(find.text('Code'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Verify safety code'), findsOneWidget);
      final pending = b.mesh!.codes[a.identity]!;
      await tester.enterText(find.byType(TextField), pending.safetyCode);
      await tester.tap(find.text('Verify').last);
      await tester.pumpAndSettle();
      expect(find.text('Chat'), findsNothing);
      b.mesh!.confirm(a.identity, pending, pending.safetyCode);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(find.text('Verified mesh · Encrypted'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'from the composer');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(b.conversations.single.messages.single.text, 'from the composer');
      expect(
        a.conversations.single.messages.single.status,
        MessageStatus.delivered,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(a.mesh, isNull);
      expect(find.text('Find a chat'), findsOneWidget);
      await b.stop();
    },
  );
}
