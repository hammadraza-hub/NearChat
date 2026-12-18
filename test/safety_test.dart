import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Radio;
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/services/frames.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/safety_screens.dart';
import 'package:nearchat/ui/screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SafetyRadio implements Radio {
  late Receive receive;
  final sent = <Packet>[];
  int stops = 0;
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
  Future<void> join(String link) async {}
  @override
  Future<void> send(String link, Packet data) async {
    sent.add(data);
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

void main() {
  const blockedId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const ownerId = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  const peer = Peer(blockedId, 'Sara');

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('blocking persists, rejects requests and can be undone', () async {
    final prefs = await SharedPreferences.getInstance();
    final radio = SafetyRadio();
    final state = AppState(prefs, transport: radio);
    await state.blockUser(peer);
    final restored = AppState(prefs, transport: SafetyRadio());
    expect(restored.blockedUsers[blockedId], 'Sara');
    await state.start(hosting: true);
    radio.receive('peer', {'t': 'ask', 'who': peer.toJson()});
    await Future<void>.delayed(Duration.zero);
    expect(state.requests, isEmpty);
    expect(radio.sent.last['t'], 'no');
    await state.unblockUser(peer);
    radio.receive('peer', {'t': 'ask', 'who': peer.toJson()});
    expect(state.requests.values.single.id, blockedId);
    await state.answer('peer', true);
    expect(state.current, isNotNull);
    await state.blockUser(peer);
    expect(state.active, isFalse);
    expect(state.current, isNull);
    expect(radio.stops, 1);
    await state.start(hosting: true);
    radio.receive('peer', {'t': 'ask', 'who': peer.toJson()});
    expect(state.requests, isEmpty);
    await state.stop();
    state.dispose();
    restored.dispose();
  });

  test('group roster with blocked person ends guest session', () async {
    final prefs = await SharedPreferences.getInstance();
    final radio = SafetyRadio();
    final state = AppState(prefs, transport: radio);
    await state.blockUser(peer);
    await state.start(hosting: false);
    await state.join('host');
    radio.receive('host', {
      't': 'yes',
      'room': 'cccccccccccccccccccccccccccccccc',
      'title': 'Group',
      'who': {'id': ownerId, 'name': 'Ali'},
      'others': [peer.toJson()],
    });
    await Future<void>.delayed(Duration.zero);
    expect(state.active, isFalse);
    expect(state.current, isNull);
    state.dispose();
  });

  testWidgets(
    'report lets user review an email draft without chat attachment',
    (tester) async {
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final sent = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        sent.add(call);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(home: ReportUserScreen(peer: peer)),
      );
      await tester.tap(find.text('Open email draft'));
      await tester.pump();
      expect(find.text('Choose a reason for your report.'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Harassment or threats').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Details (optional)'),
        'Unwanted contact',
      );
      await tester.ensureVisible(find.text('Open email draft'));
      await tester.tap(find.text('Open email draft'));
      await tester.pumpAndSettle();
      final uri = Uri.parse(sent.single.arguments['url'] as String);
      expect(uri.scheme, 'mailto');
      expect(uri.path, 'hammadrazaworking@gmail.com');
      expect(uri.queryParameters['body'], contains('Unwanted contact'));
      expect(uri.queryParameters['body'], contains(blockedId));
    },
  );

  testWidgets('chat details can block and settings can unblock a user', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs);
    final chat = state.openPrivate(peer);
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(state: state, chat: chat),
      ),
    );
    await tester.tap(find.byTooltip('Chat details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sara').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block'));
    await tester.pumpAndSettle();
    expect(state.isBlocked(peer.id), isTrue);
    expect(find.text('User blocked'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(home: BlockedUsersScreen(state: state)),
    );
    await tester.tap(find.text('Manage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unblock'));
    await tester.pumpAndSettle();
    expect(state.isBlocked(peer.id), isFalse);
    expect(find.text('No blocked users'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
}
