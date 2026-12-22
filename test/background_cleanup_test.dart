import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/chat_transport.dart';
import 'package:nearchat/state/app_state.dart';
import 'reconnect_test.dart' show MemoryPreferences;

class BackgroundProbe extends BluetoothRadio {
  int stops = 0;
  @override
  Future<void> stopBackgroundService() async {
    stops++;
  }

  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'terminal disconnect releases background service; reconnect retains it',
    () async {
      final radio = BackgroundProbe();
      final state = AppState(MemoryPreferences(), transport: radio);
      await state.stop('Disconnected after blocking a user.');
      expect(radio.stops, 1);
      await state.stop('Waiting for direct reconnect', true);
      await state.stop('Waiting for relay reconnect', false, true);
      expect(radio.stops, 1);
      await state.stop();
      expect(radio.stops, 2);
      state.dispose();
    },
  );
}
