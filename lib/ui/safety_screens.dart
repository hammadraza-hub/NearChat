import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/safety_config.dart';
import '../domain/chat.dart';
import '../state/app_state.dart';

Future<void> showUserSafetyActions(
  BuildContext context,
  AppState state,
  Peer peer,
) async {
  final blocked = state.isBlocked(peer.id);
  final action = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(peer.name),
      content: Text(
        blocked
            ? 'This user is blocked on this device.'
            : 'Blocking prevents connections with this user on this device. '
                  'An active chat or group will disconnect.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, 'report'),
          child: const Text('Report user'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, 'block'),
          child: Text(blocked ? 'Unblock' : 'Block'),
        ),
      ],
    ),
  );
  if (!context.mounted || action == null) return;
  if (action == 'report') {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => ReportUserScreen(peer: peer)),
    );
    return;
  }
  try {
    if (blocked) {
      await state.unblockUser(peer);
    } else {
      await state.blockUser(peer);
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(blocked ? 'User unblocked.' : 'User blocked.')),
    );
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not save your choice. Please try again.'),
      ),
    );
  }
}

class BlockedUsersScreen extends StatelessWidget {
  const BlockedUsersScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Blocked users')),
    body: ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final users = state.blockedUsers.entries.toList();
        if (users.isEmpty) {
          return const Center(child: Text('No blocked users'));
        }
        return ListView.builder(
          itemCount: users.length,
          itemBuilder: (context, index) {
            final entry = users[index];
            final peer = Peer(entry.key, entry.value);
            return ListTile(
              leading: const Icon(Icons.block),
              title: Text(peer.name),
              subtitle: Text('ID: ${peer.id}'),
              trailing: TextButton(
                onPressed: () => showUserSafetyActions(context, state, peer),
                child: const Text('Manage'),
              ),
            );
          },
        );
      },
    ),
  );
}

class ReportUserScreen extends StatefulWidget {
  const ReportUserScreen({super.key, required this.peer});
  final Peer peer;

  @override
  State<ReportUserScreen> createState() => _ReportUserScreenState();
}

class _ReportUserScreenState extends State<ReportUserScreen> {
  final details = TextEditingController();
  late final email = TextEditingController(text: reportSupportEmail);
  String? reason;

  @override
  void dispose() {
    details.dispose();
    email.dispose();
    super.dispose();
  }

  String reportText() => [
    'Bluetooth Chat user report',
    'User name: ${widget.peer.name}',
    'User ID: ${widget.peer.id}',
    'Reason: ${reason ?? 'Not selected'}',
    if (details.text.trim().isNotEmpty) 'Details: ${details.text.trim()}',
  ].join('\n');

  Future<void> compose() async {
    final recipient = email.text.trim();
    if (reason == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a reason for your report.')),
      );
      return;
    }
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(recipient)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid support email address.')),
      );
      return;
    }
    final query = {'subject': 'Bluetooth Chat user report', 'body': reportText()}
        .entries
        .map(
          (e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
        )
        .join('&');
    final uri = Uri(scheme: 'mailto', path: recipient, query: query);
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open an email app. Copy the report to share it.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Report user')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(widget.peer.name, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Choose a reason and add any details you want to share. '
          'The draft includes the user’s name, ID, reason and your details. '
          'Your email app opens it for you to review and send. '
          'Your chats and media are not attached automatically.',
        ),
        if (reportSupportEmail.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Report recipient: $reportSupportEmail'),
        ],
        const SizedBox(height: 20),
        DropdownButtonFormField<String>(
          initialValue: reason,
          decoration: const InputDecoration(labelText: 'Reason'),
          items: [
            for (final label in [
              'Harassment or threats',
              'Hate or abuse',
              'Sexual content',
              'Spam or fraud',
              'Other',
            ])
              DropdownMenuItem(value: label, child: Text(label)),
          ],
          onChanged: (value) => setState(() => reason = value),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: details,
          maxLength: 2000,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(labelText: 'Details (optional)'),
        ),
        if (reportSupportEmail.isEmpty) ...[
          const SizedBox(height: 12),
          TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Support email',
              helperText: 'The app owner has not configured an address yet.',
            ),
          ),
        ],
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: compose,
          icon: const Icon(Icons.email_outlined),
          label: const Text('Open email draft'),
        ),
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: reportText()));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Report copied. Share it with support.'),
              ),
            );
          },
          icon: const Icon(Icons.copy),
          label: const Text('Copy report'),
        ),
      ],
    ),
  );
}
