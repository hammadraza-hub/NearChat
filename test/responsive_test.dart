import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/app.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'bluetooth_mesh_router_test.dart' show FakeRadio;

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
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
      // The nearby radar intentionally repeats while scanning. Layout checks
      // should settle navigation, not wait for that animation to end.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'profile.name': 'Ayesha',
        'bluetooth.relayAllowed': true,
        'legal.acceptedTermsVersion': 1,
      });
      final state = AppState(
        await SharedPreferences.getInstance(),
        transport: FakeRadio(),
      );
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
      await state.stop();
      state.dispose();
    });
  }
}
