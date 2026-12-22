import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/mesh_cipher.dart';
import 'package:nearchat/services/mesh_handshake.dart';
import 'package:nearchat/ui/safety_code_dialog.dart';
import 'package:nearchat/services/contact_qr.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  testWidgets(
    'scanning verifies locally and keeps a reciprocal QR visible for the other phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final alice = await MeshHandshake.create('alice'),
          bob = await MeshHandshake.create('bob');
      final pending = await alice.prepare('bob', bob.publicKey);
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => SafetyCodeDialog(
                  peerName: 'Bob',
                  pending: pending,
                  scanCode: (_) async => SafetyQr.encode(pending.safetyCode),
                  verifyCode: (code) {
                    calls++;
                    return pending.confirm(code);
                  },
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Show my safety QR'));
      await tester.tap(find.text('Show my safety QR'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Scan safety QR'));
      await tester.tap(find.text('Scan safety QR'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Verified on this phone'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(SafetyCodeDialog), findsNothing);
    },
  );
  testWidgets('verification callback installs the matching session', (
    tester,
  ) async {
    final alice = await MeshHandshake.create('alice');
    final bob = await MeshHandshake.create('bob');
    final pending = await alice.prepare('bob', bob.publicKey);
    var calls = 0;
    MeshCipher? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<MeshCipher>(
                context: context,
                builder: (_) => SafetyCodeDialog(
                  peerName: 'Bob',
                  pending: pending,
                  verifyCode: (code) {
                    calls++;
                    return pending.confirm(code);
                  },
                ),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('Verify'));
    await tester.pump();
    expect(calls, 0);
    await tester.enterText(find.byType(TextField), pending.safetyCode);
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(result, isNotNull);
  });

  testWidgets('wrong code cannot activate the peer session', (tester) async {
    final alice = await MeshHandshake.create('alice');
    final bob = await MeshHandshake.create('bob');
    final pending = await alice.prepare('bob', bob.publicKey);
    MeshCipher? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<MeshCipher>(
                context: context,
                builder: (_) =>
                    SafetyCodeDialog(peerName: 'Bob', pending: pending),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('Verify'));
    await tester.pump();
    expect(find.text('The codes do not match.'), findsOneWidget);
    expect(result, isNull);
    await tester.enterText(find.byType(TextField), pending.safetyCode);
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(find.byType(SafetyCodeDialog), findsNothing);
  });
}
