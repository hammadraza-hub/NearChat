import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/services/android_nearby.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/range_status_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'status distinguishes supported hardware from actual 1M link on a small phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        AndroidNearby.channel,
        (MethodCall call) async => {
          'codedSupported': true,
          'advertising': 'Legacy 1M (Coded unavailable)',
          'scanning': '1M + Coded · balanced',
          'background': true,
          'links': ['TX 1M / RX 1M'],
        },
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(AndroidNearby.channel, null),
      );
      SharedPreferences.setMockInitialValues({});
      final state = AppState(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        MaterialApp(home: RangeStatusScreen(state: state)),
      );
      await tester.pump();
      expect(find.text('Coded PHY supported'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('TX 1M / RX 1M'), 100);
      expect(find.text('TX 1M / RX 1M'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    },
  );
}
