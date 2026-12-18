import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/mesh_cipher.dart';
import 'package:nearchat/services/mesh_handshake.dart';
import 'package:nearchat/ui/safety_code_dialog.dart';

void main() {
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
