import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/app.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/splash.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'bluetooth.relayAllowed': true,
      'legal.acceptedTermsVersion': 1,
    });
  });

  testWidgets('Splash runs once and opens the saved profile in both themes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState(await SharedPreferences.getInstance());
    await state.setName('Ali');
    var loads = 0;
    await tester.pumpWidget(
      NearChatStartup(
        load: () async {
          loads++;
          return state;
        },
      ),
    );
    expect(find.byType(SplashScreen), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 850));
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.text('Bluetooth Chat'), findsOneWidget);
    await tester.pumpAndSettle();
    for (final dark in [false, true]) {
      await state.setDarkMode(dark);
      await tester.pumpAndSettle();
      expect(find.byType(SplashScreen), findsNothing);
      final title = tester.element(find.text('Bluetooth Chat'));
      expect(Theme.of(title).appBarTheme.backgroundColor, skyBlue);
      expect(Theme.of(title).appBarTheme.foregroundColor, Colors.white);
      expect(
        Theme.of(title).brightness,
        dark ? Brightness.dark : Brightness.light,
      );
      expect(tester.takeException(), isNull);
    }
    expect(loads, 1);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets('Tap skips the intro without skipping local storage setup', (
    tester,
  ) async {
    final ready = Completer<AppState>();
    final state = AppState(await SharedPreferences.getInstance());
    await tester.pumpWidget(NearChatStartup(load: () => ready.future));
    await tester.tap(find.byType(SplashScreen));
    await tester.pump();
    expect(find.byType(TextFormField), findsNothing);
    ready.complete(state);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.byType(TextFormField), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets('Startup failure leaves the splash and shows the recovery hint', (
    tester,
  ) async {
    await tester.pumpWidget(
      NearChatStartup(load: () async => throw StateError('Storage failed')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.textContaining('restart the app'), findsOneWidget);
  });
}
