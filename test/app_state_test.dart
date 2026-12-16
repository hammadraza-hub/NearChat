import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/state/app_state.dart';

void main() {
  late AppState state;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    state = AppState(await SharedPreferences.getInstance());
  });
  tearDown(() => state.dispose());

  test('profile survives a new state instance; chats do not', () async {
    await state.setName('  Ayesha  ');
    final chat = state.openPrivate(DemoTransport.peers.first);
    state.addPreviewMessage(chat, 'hello');
    final restored = AppState(await SharedPreferences.getInstance());
    expect(restored.name, 'Ayesha');
    expect(restored.conversations, isEmpty);
    restored.dispose();
  });

  test('private chat is reused and preview messages never claim delivery', () {
    final peer = DemoTransport.peers.first;
    final chat = state.openPrivate(peer);
    expect(state.openPrivate(peer), same(chat));
    state.addPreviewMessage(chat, '   ');
    expect(chat.messages, isEmpty);
    state.addPreviewMessage(chat, '  Salam 👋  ');
    expect(chat.messages.single.text, 'Salam 👋');
    expect(chat.messages.single.status, MessageStatus.localPreview);
  });

  test('group requires a name and two other members', () {
    expect(
      () => state.createGroup('', DemoTransport.peers),
      throwsArgumentError,
    );
    expect(
      () => state.createGroup('Friends', [DemoTransport.peers.first]),
      throwsArgumentError,
    );
    expect(state.createGroup('Friends', DemoTransport.peers).isGroup, isTrue);
  });

  test('cleared conversations reject new messages', () {
    final chat = state.openPrivate(DemoTransport.peers.first);
    state.clearChats();
    expect(() => state.addPreviewMessage(chat, 'hello'), throwsStateError);
  });
}
