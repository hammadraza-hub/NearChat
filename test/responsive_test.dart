import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/app.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(844, 390),
    const Size(1024, 768),
  ]) {
    testWidgets('navigation fits on ${size.width} by ${size.height}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'profile.name': 'Ayesha',
        'bluetooth.relayAllowed': true,
        'legal.acceptedTermsVersion': 1,
      });
      final state = AppState(await SharedPreferences.getInstance());
      await state.load();
      await tester.pumpWidget(NearChatApp(state: state));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(Navigator)).width,
        size.width > 900 ? 720.0 : size.width,
      );
      for (final tab in ['Nearby', 'Settings', 'Chats']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    });
  }
}
