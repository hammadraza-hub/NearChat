import 'package:material_ui/material_ui.dart';
import '../services/usage_analytics.dart';

class AnalyticsSettings extends StatelessWidget {
  const AnalyticsSettings({super.key, required this.analytics});
  final UsageAnalytics analytics;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: analytics,
    builder: (context, _) => !analytics.sink.supported
        ? const SizedBox.shrink()
        : SwitchListTile(
            title: const Text('Usage analytics (optional)'),
            subtitle: const Text(
              'Share app usage and device information with Google Firebase to help improve NearChat. Messages, names, contacts and QR contents are excluded. You can turn this off anytime.',
            ),
            value: analytics.enabled,
            onChanged: analytics.saving
                ? null
                : (value) async {
                    final saved = await analytics.setEnabled(value);
                    if (!saved && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Could not apply analytics choice. Please try again.',
                          ),
                        ),
                      );
                    }
                  },
          ),
  );
}
