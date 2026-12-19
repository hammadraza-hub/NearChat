import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/app.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/discovery_radar.dart';

class ScanRadio extends BluetoothRadio {
  late void Function(Peer) discover;
  @override
  Future<void> start(
    bool host,
    Receive onPacket,
    void Function(Peer) found,
    void Function(String) lost,
  ) async {
    discover = found;
  }

  @override
  Future<void> join(String link) async {}
  @override
  Future<void> send(String link, Packet data) async {}
  @override
  Future<void> stop() async {}
}

void main() {
  testWidgets(
    'Find a chat sweeps until scan ends, counts matches and stops on join',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'profile.name': 'Ali',
        'bluetooth.relayAllowed': true,
        'legal.acceptedTermsVersion': 1,
      });
      final radio = ScanRadio();
      final state = AppState(
        await SharedPreferences.getInstance(),
        transport: radio,
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(NearChatApp(state: state));
      await state.stop();
      await tester.pump();
      await tester.tap(find.text('New chat'));
      await tester.pumpAndSettle();
      final radar = find.byType(DiscoveryRadar);
      expect(radar, findsNothing);
      await tester.tap(find.text('Find a chat'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<DiscoveryRadar>(radar).count, 0);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      radio.discover(const Peer('a', 'Bluetooth Chat • A'));
      radio.discover(const Peer('a', 'Bluetooth Chat • A'));
      await tester.pump();
      expect(find.text('1 chat found'), findsOneWidget);
      expect(tester.widget<DiscoveryRadar>(radar).count, 1);
      expect(tester.widget<DiscoveryRadar>(radar).scanning, isTrue);
      radio.onScanFinished!();
      await tester.pumpAndSettle();
      expect(tester.widget<DiscoveryRadar>(radar).scanning, isFalse);
      expect(find.textContaining('Scan complete'), findsOneWidget);
      await tester.tap(find.text('Join'));
      await tester.pumpAndSettle();
      expect(radar, findsNothing);
      await state.stop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find a chat'));
      await tester.pump();
      expect(tester.widget<DiscoveryRadar>(radar).scanning, isTrue);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(radar, findsNothing);
      await state.start(hosting: true);
      await tester.pumpAndSettle();
      expect(radar, findsNothing);
      await state.stop();
      await state.start(hosting: false, usePaired: true);
      await tester.pumpAndSettle();
      expect(radar, findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('reduced motion and completed scans have no continuous ticker', (
    tester,
  ) async {
    Widget build(bool reduce, bool scanning) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(320, 560),
          disableAnimations: reduce,
        ),
        child: DiscoveryRadar(scanning: scanning, count: 2),
      ),
    );
    await tester.pumpWidget(build(true, true));
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(build(false, true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpWidget(build(false, false));
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
  });
}
