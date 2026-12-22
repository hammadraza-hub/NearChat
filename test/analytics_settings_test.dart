import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/services/usage_analytics.dart';
import 'package:nearchat/ui/analytics_settings.dart';
import 'usage_analytics_test.dart' show FakeAnalyticsSink;

void main() {
  testWidgets(
    'optional analytics switch discloses data and persists withdrawal',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final sink = FakeAnalyticsSink();
      final analytics = UsageAnalytics(prefs, sink: sink);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(children: [AnalyticsSettings(analytics: analytics)]),
          ),
        ),
      );
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        false,
      );
      expect(
        find.textContaining(
          'Messages, names, contacts and QR contents are excluded',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(prefs.getBool(UsageAnalytics.preferenceKey), true);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(prefs.getBool(UsageAnalytics.preferenceKey), false);
      expect(sink.settings, [true, false]);
      await tester.pumpWidget(const SizedBox());
      analytics.dispose();
    },
  );
}
