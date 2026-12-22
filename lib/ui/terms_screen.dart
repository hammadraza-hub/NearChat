import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/legal_links.dart';

class TermsScreen extends StatefulWidget {
  const TermsScreen({super.key, this.onAccept});

  final Future<void> Function()? onAccept;

  @override
  State<TermsScreen> createState() => _TermsScreenState();
}

class _TermsScreenState extends State<TermsScreen> {
  bool agreed = false;
  bool saving = false;

  Future<void> accept() async {
    setState(() => saving = true);
    try {
      await widget.onAccept!();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save your choice. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> openPublishedTerms() async {
    final uri = Uri.tryParse(termsAndConditionsUrl.trim());
    var opened = false;
    if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
      try {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open this link. Please try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final accepting = widget.onAccept != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Terms & Conditions'),
        automaticallyImplyLeading: !accepting,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                children: [
                  Text(
                    'Using Bluetooth Chat',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Please read these terms before using Bluetooth Chat. They apply to messages, photos, audio and other content you share.',
                  ),
                  const SizedBox(height: 20),
                  const _TermsSection(
                    title: 'Respect and safety',
                    body:
                        'Do not use Bluetooth Chat to harass, bully, threaten, impersonate, defraud or exploit others. Do not share unlawful content, sexual content involving minors, non-consensual intimate images, hate, or content that encourages violence. Only share content you have the right and permission to share.',
                  ),
                  const _TermsSection(
                    title: 'Nearby connections',
                    body:
                        'Bluetooth depends on permissions, device support, distance and the app being open. In direct groups the host reads and relays messages. After you allow relaying, Nearby automatically connects participating phones, shares names, device IDs and routes, and forwards encrypted packets while connected. You can withdraw relay permission in Settings.',
                  ),
                  const _TermsSection(
                    title: 'Your messages and data',
                    body:
                        'Legacy direct and paired chats do not use end-to-end encryption. Nearby chat encrypts messages and media separately for each connected recipient. Your QR is a private invitation. Share it only with your intended contact. This phone saves a separate key for each contact to reconnect. Recipients can keep copies. Chat history stays on your device without cloud backup. Clearing app data or uninstalling can erase it.',
                  ),
                  const _TermsSection(
                    title: 'Optional usage analytics',
                    body:
                        'If you enable Usage analytics, Google Firebase collects app usage, device information and an analytics installation identifier. NearChat does not include your messages, profile name, contacts or QR contents in its analytics events. Analytics is off by default and can be changed in Settings.',
                  ),
                  const _TermsSection(
                    title: 'Your responsibility',
                    body:
                        'Follow applicable laws and respect other people’s privacy. Bluetooth connections and message delivery can be interrupted, so do not rely on Bluetooth Chat for emergency communications.',
                  ),
                  if (termsAndConditionsUrl.trim().isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: openPublishedTerms,
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Open published terms'),
                      ),
                    ),
                ],
              ),
            ),
            if (accepting)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: agreed,
                      onChanged: saving
                          ? null
                          : (value) => setState(() => agreed = value ?? false),
                      title: const Text(
                        'I have read and agree to the Terms & Conditions',
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                    FilledButton(
                      onPressed: agreed && !saving ? accept : null,
                      child: Text(saving ? 'Saving…' : 'Agree and continue'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TermsSection extends StatelessWidget {
  const _TermsSection({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(body),
      ],
    ),
  );
}
