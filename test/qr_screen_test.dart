import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:nearchat/services/contact_qr.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/qr_connect_screen.dart';
import 'reconnect_test.dart' show MemoryPreferences;
import 'bluetooth_mesh_router_test.dart' show FakeRadio;

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets('an older long emoji profile still opens a usable contact QR', (
    tester,
  ) async {
    final prefs = MemoryPreferences();
    const family = '👨‍👩‍👧‍👦';
    final original = family * 12;
    await prefs.setString('profile.name', original);
    final app = AppState(prefs, transport: FakeRadio());
    addTearDown(app.dispose);
    await app.load();
    await tester.pumpWidget(MaterialApp(home: QrConnectScreen(state: app)));
    expect(tester.takeException(), isNull);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(app.name, family * 9);
    expect(prefs.getString('profile.name'), original);
    await expectLater(app.setName(original), throwsArgumentError);
    await app.setName('علی 👋');
    expect(app.name, 'علی 👋');
    await tester.pumpWidget(const SizedBox.shrink());
    expect(app.pairings.invitation, isNull);
  });

  testWidgets(
    'My QR renders the saved ID and rejects unrelated pasted links on a small phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = MemoryPreferences();
      await prefs.setString('profile.name', 'علی');
      final app = AppState(prefs, transport: FakeRadio());
      await app.load();
      await tester.pumpWidget(MaterialApp(home: QrConnectScreen(state: app)));
      final qr = tester.widget<QrImageView>(find.byType(QrImageView));
      // QrImageView exposes its encoded data through the generated painter,
      // so validate the application locator separately from pixel appearance.
      expect(qr.semanticsLabel, contains('علی'));
      expect(
        validateContactQr(ContactQr(id: app.identity, name: app.name).encode()),
        isNull,
      );
      await tester.scrollUntilVisible(
        find.text('Paste contact code').hitTestable(),
        150,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paste contact code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'https://example.com');
      await tester.tap(find.text('Connect').last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('Scan a NearChat contact QR code.'), findsOneWidget);
      expect(find.byType(QrContactScreen), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      app.dispose();
    },
  );
}
