import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/services/app_engagement.dart';
import 'package:nearchat/ui/app_store_widgets.dart';
import 'app_engagement_test.dart' show FakeStore, updateInfo;

void main() {
  late FakeStore store;
  late AppEngagement engagement;
  setUp(() async {
    SharedPreferences.setMockInitialValues({AppEngagement.launchesKey: 1});
    store = FakeStore();
    store.value = updateInfo(
      availability: UpdateAvailability.updateNotAvailable,
    );
    engagement = AppEngagement(
      await SharedPreferences.getInstance(),
      store: store,
    );
    await engagement.recordLaunch();
  });
  tearDown(() async {
    engagement.dispose();
    await store.events.close();
  });
  Widget home() => MaterialApp(
    home: Scaffold(
      body: ListView(
        children: [
          AppStoreNotices(engagement: engagement),
          const Text('Chats remain available'),
          AppStoreSettings(engagement: engagement),
        ],
      ),
    ),
  );

  testWidgets(
    'second launch card fits small screen and dismiss persists through rebuild/resume',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      expect(find.text('Review NearChat'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Review NearChat'), findsNothing);
      expect(store.reviews, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      expect(find.text('Review NearChat'), findsNothing);
      await tester.tap(find.text('Write a review'));
      await tester.pumpAndSettle();
      expect(store.reviews, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'review action opens listing without falsely claiming submission',
    (tester) async {
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Write review'));
      await tester.pumpAndSettle();
      expect(store.reviews, 1);
      expect(find.text('Review NearChat'), findsNothing);
      expect(find.textContaining('submitted'), findsNothing);
    },
  );

  testWidgets('update ready waits for explicit restart confirmation', (
    tester,
  ) async {
    await engagement.claimReview();
    store.value = updateInfo(status: InstallStatus.downloaded);
    await tester.pumpWidget(home());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restart to install').first);
    await tester.pumpAndSettle();
    expect(find.text('Restart to update?'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(store.installsCount, 0);
    await tester.tap(find.text('Restart to install').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restart'));
    await tester.pump();
    expect(store.installsCount, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
