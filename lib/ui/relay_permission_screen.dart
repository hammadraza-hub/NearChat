import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'analytics_settings.dart';

class RelayPermissionScreen extends StatefulWidget {
  const RelayPermissionScreen({super.key, required this.state});
  final AppState state;

  @override
  State<RelayPermissionScreen> createState() => _RelayPermissionScreenState();
}

class _RelayPermissionScreenState extends State<RelayPermissionScreen> {
  bool saving = false;
  String? feedback;

  Future<void> allow() async {
    setState(() {
      saving = true;
      feedback = null;
    });
    try {
      await widget.state.allowRelay();
    } catch (e) {
      if (mounted) {
        setState(
          () => feedback = switch (e) {
            StateError() => e.message,
            PlatformException() =>
              e.message ?? 'Allow nearby devices and try again.',
            _ => 'Could not enable relaying. Try again.',
          },
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Relay permission')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Allow this phone to relay messages?',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          const Text(
            'With Bluetooth on, this phone can automatically forward encrypted messages between people beyond direct range. On Android, an ongoing notification keeps relay active while the app is in the background. Relaying uses battery. Force-stopping or closing the app can stop relay.',
          ),
          const SizedBox(height: 16),
          const Text(
            'Nearby participants can see your profile name and device ID. Only connected chat partners can read message content.',
          ),
          const SizedBox(height: 16),
          const Text(
            'Your choice is saved on this phone. You can withdraw permission in Settings. Relay permission is required to open chats.',
          ),
          if (feedback != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(feedback!),
            ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: saving ? null : allow,
            child: Text(
              saving ? 'Checking Bluetooth…' : 'Allow relay and continue',
            ),
          ),
          TextButton(
            onPressed: saving
                ? null
                : () => setState(
                    () => feedback =
                        'Relaying is off. Allow it here when you are ready to continue.',
                  ),
            child: const Text('Not now'),
          ),
          AnalyticsSettings(analytics: widget.state.analytics),
        ],
      ),
    ),
  );
}
