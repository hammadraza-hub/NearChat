import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Settings opens the configured privacy policy', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance());
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsScreen(state: state)),
      ),
    );
    await tester.scrollUntilVisible(find.text('Privacy Policy'), 200);
    await tester.tap(find.text('Privacy Policy'));
    await tester.pump();
    expect(calls.single.method, 'launch');
    expect(
      calls.single.arguments['url'],
      'https://awaisahmd.me/privacy/bluetooth-chat-privacy-policy.html',
    );
    expect(find.text('Terms & Conditions'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets('HTTPS links open externally and errors are shown', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance());
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return calls.length == 1;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final settings = SettingsScreen(state: state);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: settings)));
    final context = tester.element(find.byType(SettingsScreen));
    await settings.openLegalDocument(
      context,
      'https://nearchat.example/privacy',
    );
    expect(calls.single.method, 'launch');
    expect(calls.single.arguments['url'], 'https://nearchat.example/privacy');
    expect(calls.single.arguments['useWebView'], false);
    await settings.openLegalDocument(context, 'https://nearchat.example/terms');
    await tester.pump();
    expect(
      find.text('Could not open this link. Please try again.'),
      findsOneWidget,
    );
    await settings.openLegalDocument(context, 'javascript:alert(1)');
    expect(calls.length, 2);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
}
