import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nearchat/app.dart';
import 'package:nearchat/config/legal_links.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/ui/terms_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'Existing users must agree before opening chats and consent survives restart',
    (tester) async {
      SharedPreferences.setMockInitialValues({'profile.name': 'Ali'});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState(prefs);
      await tester.pumpWidget(NearChatApp(state: state));
      expect(find.byType(TermsScreen), findsOneWidget);
      expect(find.text('New chat'), findsNothing);
      final continueButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Agree and continue'),
      );
      expect(continueButton.onPressed, isNull);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.text('Agree and continue'));
      await tester.pumpAndSettle();
      expect(prefs.getInt(acceptedTermsKey), currentTermsVersion);
      expect(find.byType(TermsScreen), findsNothing);
      expect(find.text('New chat'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      state.dispose();

      final restored = AppState(prefs);
      await tester.pumpWidget(NearChatApp(state: restored));
      expect(find.byType(TermsScreen), findsNothing);
      expect(find.text('New chat'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      restored.dispose();
    },
  );

  testWidgets('An older terms version is presented again', (tester) async {
    SharedPreferences.setMockInitialValues({
      'profile.name': 'Ali',
      acceptedTermsKey: currentTermsVersion - 1,
    });
    final state = AppState(await SharedPreferences.getInstance());
    await tester.pumpWidget(NearChatApp(state: state));
    expect(find.byType(TermsScreen), findsOneWidget);
    expect(find.text('New chat'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
}
