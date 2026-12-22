import 'package:material_ui/material_ui.dart';

import '../domain/chat.dart';
import '../state/app_state.dart';
import 'discovery_radar.dart';
import 'safety_screens.dart';
import 'qr_connect_screen.dart';

class MeshPanel extends StatelessWidget {
  const MeshPanel({super.key, required this.state, required this.open});
  final AppState state;
  final ValueChanged<Conversation> open;

  Future<void> _addContact(BuildContext context, Peer peer) async {
    final chat = await Navigator.push<Conversation>(
      context,
      MaterialPageRoute(
        builder: (_) => QrConnectScreen(state: state, target: peer),
      ),
    );
    if (context.mounted && chat != null) open(chat);
  }

  Future<void> _group(BuildContext context, List<Peer> people) async {
    final ids = <String>{};
    var title = '';
    final create = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('New group'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  maxLength: 40,
                  decoration: const InputDecoration(labelText: 'Group name'),
                  onChanged: (value) => update(() => title = value.trim()),
                ),
                const Text(
                  'Choose 2 to 6 people. Everyone must connect to each other and accept the invitation.',
                ),
                for (final p in people)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(p.name),
                    value: ids.contains(p.id),
                    onChanged: ids.length == 6 && !ids.contains(p.id)
                        ? null
                        : (v) => update(() {
                            if (v == true) {
                              ids.add(p.id);
                            } else {
                              ids.remove(p.id);
                            }
                          }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: ids.length < 2 || title.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Invite'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || create != true) return;
    try {
      state.createMeshGroup(title, ids);
    } on StateError catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mesh = state.mesh!;
    final theme = Theme.of(context);
    final verified = mesh.paths.values
        .where((r) => mesh.verified(r.peer.id))
        .map((r) => r.peer)
        .toList();
    final groups = state.conversations.where((c) => c.mesh && c.isGroup);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Text(text, style: theme.textTheme.titleMedium),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Nearby chat', style: theme.textTheme.headlineSmall),
            ),
            TextButton(
              onPressed: state.busy ? null : () => state.stop(),
              child: const Text('Disconnect'),
            ),
          ],
        ),
        if (state.busy) const LinearProgressIndicator(),
        QrActions(state: state, open: open),
        if (mesh.paths.isEmpty && mesh.requests.isEmpty) ...[
          DiscoveryRadar(
            count: state.nearby.length,
            scanning: state.active && mesh.outgoing == null,
          ),
          const Text(
            'Looking for people within reach of this phone or a nearby relay.',
          ),
        ],
        const SizedBox(height: 8),
        const Text(
          'Add each person once by QR. Switch between private chats in Chats without disconnecting.',
        ),
        if (mesh.paths.isNotEmpty) heading('People within reach'),
        for (final path in mesh.paths.values)
          Builder(
            builder: (context) {
              final p = path.peer;
              final ready = mesh.verified(p.id);
              final waiting = mesh.verifying(p.id);
              final saved = state.pairings.saved(p.id) != null;
              final reach = path.hops.length == 1
                  ? 'Direct link'
                  : '${path.hops.length} hops';
              return Card(
                child: ListTile(
                  leading: Icon(
                    ready ? Icons.chat_bubble_outline : Icons.person_outline,
                    color: ready ? theme.colorScheme.primary : null,
                  ),
                  title: Text(p.name),
                  subtitle: Text(
                    '$reach · ${ready
                        ? "Online"
                        : waiting
                        ? "Connecting…"
                        : saved
                        ? "Saved"
                        : "Nearby"}',
                  ),
                  onTap: () => showUserSafetyActions(context, state, p),
                  trailing: TextButton(
                    onPressed: ready
                        ? () => open(state.privateChatFor(p.id)!)
                        : waiting
                        ? null
                        : saved
                        ? () => mesh.connect(p.id)
                        : () => _addContact(context, p),
                    child: Text(
                      ready
                          ? 'Chat'
                          : waiting
                          ? 'Wait'
                          : saved
                          ? 'Connect'
                          : 'Add',
                    ),
                  ),
                ),
              );
            },
          ),

        if (state.meshInvites.isNotEmpty) heading('Invitations'),
        for (final c in state.meshInvites)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${c.members.first.name} invited you to ${c.title}',
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(c.members.map((p) => p.name).join(', ')),
                  if (!c.members.every((p) => mesh.verified(p.id)))
                    const Text('Connect to every member to join.'),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => state.answerInvite(c, false),
                        child: const Text('Decline'),
                      ),
                      FilledButton(
                        onPressed: c.members.every((p) => mesh.verified(p.id))
                            ? () => state.answerInvite(c, true)
                            : null,
                        child: const Text('Join group'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (groups.isNotEmpty || mesh.paths.length >= 2) heading('Groups'),
        for (final c in groups)
          ListTile(
            title: Text(c.title),
            subtitle: Text(
              state.online(c) ? 'Everyone connected' : 'Waiting for members',
            ),
            onTap: () => open(c),
            trailing: state.online(c)
                ? const Icon(Icons.chevron_right)
                : TextButton(
                    onPressed: c.members.every((p) => mesh.verified(p.id))
                        ? () => state.inviteMissing(c)
                        : null,
                    child: const Text('Reinvite'),
                  ),
          ),
        if (mesh.paths.length >= 2)
          OutlinedButton.icon(
            onPressed: verified.length < 2
                ? null
                : () => _group(context, verified),
            icon: const Icon(Icons.group_add_outlined),
            label: const Text('New group'),
          ),
      ],
    );
  }
}
