import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/domain/chat.dart';
import 'package:nearchat/services/local_history.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RecoveringHistory implements History {
  int attempts = 0;
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  Future<void> write(String value) async {
    if (++attempts == 1) throw StateError('Storage failure');
    data = value;
  }
}

class DelayedFailureHistory implements History {
  final pending = Completer<void>();
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) => pending.future;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'a failed history write is visible and a later save can recover',
    () async {
      final store = RecoveringHistory();
      final state = AppState(
        await SharedPreferences.getInstance(),
        history: store,
      );
      final chat = state.openPrivate(const Peer('example', 'Sara'));
      await Future<void>.delayed(Duration.zero);
      expect(state.error, 'Could not save history. Check device storage.');
      state.addPreviewMessage(chat, 'Hello again');
      await Future<void>.delayed(Duration.zero);
      expect(store.data, contains('Hello again'));
      expect(store.attempts, 2);
      expect(state.error, isNull);
      state.dispose();
    },
  );

  testWidgets(
    'a pending write failure after disposal does not notify disposed state',
    (tester) async {
      final store = DelayedFailureHistory();
      final state = AppState(
        await SharedPreferences.getInstance(),
        history: store,
      );
      state.openPrivate(const Peer('example', 'Sara'));
      await tester.pump();
      state.dispose();
      store.pending.completeError(StateError('Storage failure'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
