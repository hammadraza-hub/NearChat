import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/app.dart';
import 'package:nearchat/services/android_nearby.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = AndroidNearby.channel;
  const address = '00:11:22:33:44:55';
  const id = '0123456789abcdef0123456789abcdef';
  final calls = <MethodCall>[];
  final sent = <Packet>[];

  Future<void> emit(String method, Object? value) async {
    final message = channel.codec.encodeMethodCall(MethodCall(method, value));
    await messenger.handlePlatformMessage(channel.name, message, (_) {});
  }

  Future<AppState> create() async {
    final app = AppState(await SharedPreferences.getInstance());
    addTearDown(app.dispose);
    return app;
  }

  setUp(() {
    calls.clear();
    sent.clear();
    SharedPreferences.setMockInitialValues({
      'profile.name': 'Ali',
      'bluetooth.relayAllowed': true,
      'legal.acceptedTermsVersion': 1,
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'list') return {address: 'Sara phone'};
      if (call.method == 'write') {
        sent.addAll(FrameDecoder().add(call.arguments as Uint8List));
      }
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
  });

  testWidgets('scan reports a phone once and ignores results once stopped', (
    tester,
  ) async {
    final scan = AndroidNearby();
    final found = <String>[];
    await scan.scan('service', (address) async {
      found.add(address);
    }, fail);
    await emit('found', address);
    await emit('found', address);
    expect(found, [address]);
    await tester.pump(const Duration(seconds: 26));
    expect(calls.last.method, 'stopScan');
    await emit('found', 'late');
    expect(found, [address]);
    await scan.close();
  });

  testWidgets('background scan requests the filtered scan mode', (
    tester,
  ) async {
    final scan = AndroidNearby();
    await scan.scan('service', (_) async {}, fail, filtered: true);
    expect(calls.last.method, 'scanFiltered');
    await scan.close();
  });

  testWidgets(
    'empty scan ends with useful guidance and cancellation clears timer',
    (tester) async {
      final scan = AndroidNearby();
      final issues = <String>[];
      await scan.scan('service', (_) async {}, issues.add);
      await tester.pump(const Duration(seconds: 24));
      expect(issues, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(issues.single, contains('Paired phones'));
      await scan.close();
      final retry = AndroidNearby();
      await retry.scan('service', (_) async {}, issues.add);
      await emit('failure', 'Scan failed (6)');
      await retry.close();
      await tester.pump(const Duration(seconds: 30));
      expect(issues.last, 'Scan failed (6)');
      expect(issues.length, 2);
    },
  );

  test(
    'permission and Location failures surface the specific reason',
    () async {
      final app = await create();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'prepare') {
          throw PlatformException(
            code: 'location',
            message: 'Turn on Location',
          );
        }
        return null;
      });
      await app.start(hosting: false);
      expect(app.error, 'Turn on Location');
      expect(app.active || app.busy, false);
    },
  );

  test(
    'paired host reassembles split requests and never auto-accepts',
    () async {
      final app = await create();
      await app.start(hosting: true, usePaired: true);
      expect(calls.map((c) => c.method), [
        'prepare',
        'keepAlive',
        'discoveryHint',
        'listen',
      ]);
      expect(calls.first.arguments, 'paired');
      final request = {
        't': 'ask',
        'who': {'id': id, 'name': 'سارہ'},
      };
      final parts = frames(request).toList();
      await emit('data', parts.first);
      expect(app.requests, isEmpty);
      for (final part in parts.skip(1)) {
        await emit('data', part);
      }
      expect(app.requests.values.single.name, 'سارہ');
      expect(app.current, isNull);
      await app.answer(app.requests.keys.single, true);
      await Future<void>.delayed(Duration.zero);
      expect(app.current!.title, 'سارہ');
      expect(sent.first['t'], 'yes');
      await app.stop();
      expect(calls.last.method, 'stop');
    },
  );

  testWidgets(
    'choose a paired phone, join, get approval, receive and disconnect',
    (tester) async {
      final app = await create();
      await tester.pumpWidget(NearChatApp(state: app));
      Future<void> tap(String label) async {
        if (find.text(label).evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            find.text(label),
            150,
            scrollable: find.byType(Scrollable).last,
          );
        } else {
          await tester.ensureVisible(find.text(label));
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('New chat');
      await tap('Paired phones');
      await tap('Choose paired phone');
      expect(find.text('Sara phone'), findsOneWidget);
      await tap('Join');
      expect(calls.firstWhere((c) => c.method == 'connect').arguments, address);
      expect(sent.single['t'], 'ask');
      expect(app.current, isNull);
      final accepted = {
        't': 'yes',
        'room': null,
        'who': {'id': id, 'name': 'Sara'},
        'others': [],
      };
      final message = {
        't': 'msg',
        'id': id,
        'text': 'Salam 👋',
        'author': 'Sara',
      };
      await emit(
        'data',
        Uint8List.fromList(
          utf8.encode('${jsonEncode(accepted)}\n${jsonEncode(message)}\n'),
        ),
      );
      await tester.pumpAndSettle();
      expect(app.current!.messages.single.text, 'Salam 👋');
      expect(sent.last['t'], 'ack');
      await emit('closed', null);
      await tester.pumpAndSettle();
      expect(app.active, false);
      expect(app.connected, isEmpty);
      expect(app.nearby, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
