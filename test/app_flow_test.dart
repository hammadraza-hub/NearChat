import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/app.dart';
import 'package:nearchat/state/app_state.dart';

void main() {
  testWidgets(
    'first launch can reach a sample chat without Firebase or Bluetooth',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({'legal.acceptedTermsVersion': 1});
      final state = AppState(await SharedPreferences.getInstance());
      await tester.pumpWidget(NearChatApp(state: state));
      await tester.enterText(find.byType(TextFormField), 'Ayesha');
      await tester.ensureVisible(find.text('Get started'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Explore demo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Explore demo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ali'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open preview'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Camera'), findsOneWidget);
      expect(find.byTooltip('Record voice note'), findsOneWidget);
      await tester.tap(find.byTooltip('Attach photo or audio'));
      await tester.pumpAndSettle();
      for (final label in ['Camera', 'Gallery', 'Audio file', 'Voice note']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Salam');
      await tester.pump();
      await tester.tap(find.byTooltip('Add preview message'));
      await tester.pumpAndSettle();
      expect(find.text('Salam'), findsOneWidget);
      expect(find.text('Local preview · Not connected'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
      state.dispose();
    },
  );
}
