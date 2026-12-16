import 'package:material_ui/material_ui.dart';
import '../domain/chat.dart';
import 'media_widgets.dart';
import 'message_ticks.dart';
import 'splash.dart';
import '../services/chat_transport.dart';
import '../state/app_state.dart';

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
}

class DemoNotice extends StatelessWidget {
  const DemoNotice({super.key, this.chat = false});
  final bool chat;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Text(
      chat
          ? 'Preview  •  Sample messages and simulated ticks'
          : 'Preview  •  Sample contacts, saved on this browser',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 12),
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
  });
  final IconData icon;
  final String title;
  final String description;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(description, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

class EntryScreen extends StatefulWidget {
  const EntryScreen({super.key, required this.state});
  final AppState state;
  @override
  State<EntryScreen> createState() => _EntryScreenState();
}

class _EntryScreenState extends State<EntryScreen> {
  late int stage = widget.state.name.isEmpty ? 0 : 2;
  final name = TextEditingController();
  final form = GlobalKey<FormState>();
  bool saving = false;
  int avatar = 0;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> continueSetup() async {
    if (!form.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      await widget.state.setName(name.text, avatar);
      if (mounted) setState(() => stage = 1);
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (stage == 2) return HomeScreen(state: widget.state);
    if (stage == 1) {
      return BluetoothSetupScreen(
        state: widget.state,
        onContinue: () => setState(() => stage = 2),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: NearChatMark(size: 76, onBlue: false)),
                    const SizedBox(height: 24),
                    Text(
                      'NearChat',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.displaySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Chat with people nearby.\nNo internet or account needed.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 36),
                    AvatarPicker(
                      value: avatar,
                      change: (i) => setState(() => avatar = i),
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: name,
                      maxLength: 40,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Your name',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                      validator: (value) => (value ?? '').trim().isEmpty
                          ? 'Enter your name'
                          : null,
                      onFieldSubmitted: (_) {
                        if (!saving) continueSetup();
                      },
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: saving ? null : continueSetup,
                      child: Text(saving ? 'Saving…' : 'Get started'),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Your name will be visible to people you connect with.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    if (widget.state.demo) const DemoNotice(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class BluetoothSetupScreen extends StatelessWidget {
  const BluetoothSetupScreen({
    super.key,
    required this.state,
    required this.onContinue,
  });
  final AppState state;
  final VoidCallback onContinue;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Bluetooth setup')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const EmptyState(
            icon: Icons.bluetooth_rounded,
            title: 'Chat over Bluetooth',
            description:
                'Keep both phones nearby with Bluetooth on and NearChat open.',
          ),
          const Card(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.bluetooth_searching),
                  title: Text('Nearby discovery'),
                  subtitle: Text('Find phones running NearChat.'),
                ),
                ListTile(
                  leading: Icon(Icons.verified_user_outlined),
                  title: Text('Hosts approve requests'),
                  subtitle: Text(
                    'Start a chat on one phone and tap Find a chat on the other.',
                  ),
                ),
                ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('Nearby devices'),
                  subtitle: Text(
                    'Allow Bluetooth access when asked. On older Android phones, scanning may also require Location.',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: onContinue,
            child: Text(state.demo ? 'Explore demo' : 'Continue'),
          ),
        ],
      ),
    ),
  );
}

const faces = [
  Icons.person,
  Icons.pets,
  Icons.sailing,
  Icons.local_florist,
  Icons.rocket_launch,
  Icons.music_note,
];

class AvatarPicker extends StatelessWidget {
  const AvatarPicker({super.key, required this.value, required this.change});
  final int value;
  final ValueChanged<int> change;
  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 4,
    children: [
      for (int i = 0; i < faces.length; i++)
        IconButton.filledTonal(
          isSelected: i == value,
          tooltip: 'Avatar ${i + 1}',
          onPressed: () => change(i),
          icon: Icon(faces[i]),
        ),
    ],
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.state});
  final AppState state;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  AppState get s => widget.state;
  int page = 0;
  String search = '';
  void open(Conversation c) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(state: s, chat: c),
      ),
    );
  }

  Future<void> group() async {
    final chat = await Navigator.push<Conversation>(
      context,
      MaterialPageRoute(builder: (_) => CreateGroupScreen(state: s)),
    );
    if (!mounted) {
      return;
    }
    if (chat != null) {
      open(chat);
    } else if (s.active || s.busy) {
      setState(() => page = 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = s.conversations
        .where((c) => c.title.toLowerCase().contains(search.toLowerCase()))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(['NearChat', 'Nearby', 'Settings'][page]),
        actions: [
          if (page == 0)
            IconButton(
              tooltip: 'Create group',
              icon: const Icon(Icons.group_add_outlined),
              onPressed: s.active || s.busy ? null : group,
            ),
          if (page == 0)
            IconButton(
              tooltip: 'My profile',
              onPressed: () => setState(() => page = 2),
              icon: CircleAvatar(
                radius: 16,
                backgroundColor: const Color(0xFFE2F5FF),
                foregroundColor: skyBlue,
                child: Icon(faces[s.avatar], size: 20),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (s.demo) const DemoNotice(),
            if (s.error != null)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(s.error!),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: s.dismiss,
                ),
              ),
            if (s.requests.isNotEmpty)
              Card(
                child: ListTile(
                  title: Text('${s.requests.values.first.name} wants to join'),
                  subtitle: Text(s.groupName ?? 'Private chat'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Decline',
                        onPressed: () => s.answer(s.requests.keys.first, false),
                        icon: const Icon(Icons.close),
                      ),
                      IconButton.filled(
                        tooltip: 'Accept',
                        onPressed: () => s.answer(s.requests.keys.first, true),
                        icon: const Icon(Icons.check),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: switch (page) {
                1 => NearbyScreen(state: s, open: open, group: group),
                2 => SettingsScreen(state: s),
                _ => ListView(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
                  children: [
                    if (s.active)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.bluetooth_connected),
                          title: Text(s.current?.title ?? 'Bluetooth active'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => setState(() => page = 1),
                        ),
                      ),
                    if (s.conversations.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextFormField(
                          initialValue: search,
                          onChanged: (v) => setState(() => search = v),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Search chats',
                          ),
                        ),
                      ),
                    if (chats.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 52),
                        child: EmptyState(
                          icon: Icons.chat_bubble_outline,
                          title: search.isEmpty
                              ? 'Your conversations start here'
                              : 'No matches',
                          description: search.isEmpty
                              ? 'Tap New chat to find someone nearby.'
                              : 'Try a different name.',
                        ),
                      ),
                    for (final c in chats)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        leading: CircleAvatar(
                          child: c.isGroup
                              ? const Icon(Icons.group)
                              : Text(c.title.characters.first.toUpperCase()),
                        ),
                        title: Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Row(
                          children: [
                            if (c.messages.lastOrNull?.isMine == true) ...[
                              MessageTicks(message: c.messages.last),
                              const SizedBox(width: 4),
                            ],
                            Expanded(
                              child: Text(
                                c.messages.lastOrNull?.text ??
                                    'No messages yet',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (c.messages.isNotEmpty)
                              Text(
                                TimeOfDay.fromDateTime(
                                  c.messages.last.sentAt,
                                ).format(context),
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            if (c.unread > 0)
                              Badge(label: Text('${c.unread}'))
                            else if (s.current == c)
                              const Icon(Icons.bluetooth_connected, size: 16),
                          ],
                        ),
                        onTap: () => open(c),
                      ),
                  ],
                ),
              },
            ),
          ],
        ),
      ),
      floatingActionButton: page == 0
          ? FloatingActionButton.extended(
              onPressed: () => setState(() => page = 1),
              icon: const Icon(Icons.add_comment_outlined),
              label: const Text('New chat'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: page,
        onDestinationSelected: (i) => setState(() => page = i),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline),
            label: 'Chats',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: s.requests.isNotEmpty,
              child: const Icon(Icons.radar),
            ),
            label: 'Nearby',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}

class NearbyScreen extends StatelessWidget {
  const NearbyScreen({
    super.key,
    required this.state,
    required this.open,
    required this.group,
  });
  final AppState state;
  final ValueChanged<Conversation> open;
  final VoidCallback group;
  Future<void> showPaired(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Paired phones',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const Text(
                'For two Android phones. Pair them in Bluetooth settings first. Then open Paired phones in NearChat on both devices.',
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, 'host'),
                icon: const Icon(Icons.bluetooth),
                label: const Text('Start paired chat'),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(context, 'join'),
                icon: const Icon(Icons.devices),
                label: const Text('Choose paired phone'),
              ),
              TextButton(
                onPressed: state.openBluetoothSettings,
                child: const Text('Bluetooth settings'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (state.active) await state.stop();
    if (context.mounted) {
      await state.start(hosting: choice == 'host', usePaired: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = state;
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 12),
        Icon(
          s.current != null ? Icons.bluetooth_connected : Icons.radar,
          size: 80,
          color: colors.primary,
        ),
        const SizedBox(height: 16),
        Text(
          s.demo
              ? 'People around you'
              : s.current != null
              ? 'Connected'
              : s.host && s.active
              ? (s.paired
                    ? 'Waiting for paired phone'
                    : s.groupName ?? 'Broadcasting chat')
              : s.joining != null
              ? 'Waiting for approval'
              : s.active
              ? (s.paired ? 'Paired devices' : 'Looking for chats')
              : 'Chat nearby',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          s.demo
              ? 'Choose a sample contact to try the chat.'
              : s.active
              ? (s.host
                    ? s.paired
                          ? 'On the other phone, tap Paired phones, then Choose paired phone. Accept the request here.'
                          : 'Keep this screen open. On the other phone tap Find a chat, then Join. Accept the request here.'
                    : s.joining != null
                    ? 'Stay close to the host.'
                    : s.paired
                    ? 'Choose the Android phone running Start paired chat. This list includes saved devices that may be offline.'
                    : 'Keep both screens on. On the other phone, tap Start a chat.')
              : 'On one phone tap Start a chat. On the other tap Find a chat.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 22),
        if (s.busy) const LinearProgressIndicator(),
        if (s.demo) ...[
          for (final p in DemoTransport.peers)
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Text(p.name[0])),
                title: Text(p.name),
                subtitle: const Text('Demo contact'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  if (await confirm(
                        context,
                        'Chat with ${p.name}?',
                        'This sample chat stays on this browser.',
                        'Open preview',
                      ) &&
                      context.mounted) {
                    open(s.openPrivate(p));
                  }
                },
              ),
            ),
          OutlinedButton.icon(
            onPressed: group,
            icon: const Icon(Icons.group_add),
            label: const Text('Create group'),
          ),
        ] else if (!s.active && !s.busy) ...[
          FilledButton.icon(
            onPressed: () => s.start(hosting: true),
            icon: const Icon(Icons.add),
            label: const Text('Start a chat'),
          ),
          OutlinedButton.icon(
            onPressed: () => s.start(hosting: false),
            icon: const Icon(Icons.bluetooth_searching),
            label: const Text('Find a chat'),
          ),
          if (s.supportsPaired)
            OutlinedButton.icon(
              onPressed: () => showPaired(context),
              icon: const Icon(Icons.devices),
              label: const Text('Paired phones'),
            ),
          TextButton.icon(
            onPressed: group,
            icon: const Icon(Icons.group_add),
            label: const Text('Create group'),
          ),
          const SizedBox(height: 20),
          const Text(
            'Only connect with people you know. These chats do not use end-to-end encryption.',
            textAlign: TextAlign.center,
          ),
        ] else if (s.active) ...[
          if (s.current != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.chat_outlined),
                title: Text(s.current!.title),
                subtitle: const Text('Open conversation'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => open(s.current!),
              ),
            ),
          if (!s.host && s.joining == null && s.current == null) ...[
            if (s.nearby.isEmpty && !s.paired) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
              const Text('Scanning for NearChat…', textAlign: TextAlign.center),
            ],
            if (s.paired && s.nearby.isEmpty)
              const Text(
                'No paired phones. Pair the two phones in Bluetooth settings, then refresh.',
                textAlign: TextAlign.center,
              ),
            for (final p in s.nearby.values)
              Card(
                child: ListTile(
                  title: Text(p.name),
                  trailing: FilledButton(
                    onPressed: () => s.join(p.id),
                    child: const Text('Join'),
                  ),
                ),
              ),
          ],
          if (!s.busy &&
              s.current == null &&
              s.supportsPaired &&
              s.requests.isEmpty &&
              s.groupName == null) ...[
            if (!s.paired)
              TextButton.icon(
                onPressed: () => showPaired(context),
                icon: const Icon(Icons.devices),
                label: const Text('Paired phones'),
              ),
            if (s.paired && !s.host) ...[
              TextButton.icon(
                onPressed: () async {
                  await s.stop();
                  if (context.mounted) {
                    await s.start(hosting: false, usePaired: true);
                  }
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh paired devices'),
              ),
              TextButton(
                onPressed: s.openBluetoothSettings,
                child: const Text('Bluetooth settings'),
              ),
            ],
          ],
          for (final p in s.connected.values)
            ListTile(
              leading: const Icon(Icons.bluetooth_connected),
              title: Text(p.name),
              subtitle: const Text('Connected'),
            ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: s.busy ? null : () => s.stop(),
            child: Text(s.current == null ? 'Cancel' : 'Disconnect'),
          ),
        ],
      ],
    );
  }
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String body,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.state, required this.chat});
  final AppState state;
  final Conversation chat;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final input = TextEditingController();
  Conversation get c => widget.chat;
  AppState get s => widget.state;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void send() {
    try {
      s.send(c, input.text);
      input.clear();
    } catch (e) {
      showError(context, e);
    }
  }

  Future<void> details() async {
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            Text(c.title, style: Theme.of(ctx).textTheme.headlineSmall),
            ListTile(
              leading: Icon(faces[s.avatar]),
              title: Text('${s.name} (you)'),
            ),
            for (final p in c.members)
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(p.name),
              ),
            if (s.current == c)
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx, 'stop'),
                child: const Text('Disconnect'),
              )
            else
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'delete'),
                child: const Text('Delete local chat'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (result == 'stop') {
      await s.stop();
      return;
    }
    if (result == 'delete' &&
        await confirm(
          context,
          'Delete chat?',
          'This removes this conversation from this device.',
          'Delete',
        ) &&
        mounted) {
      s.forget(c);
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final online = c.demo || s.current == c;
      return Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(c.title, overflow: TextOverflow.ellipsis),
              Text(
                c.demo
                    ? 'Local preview · Not connected'
                    : online
                    ? 'Connected via Bluetooth'
                    : 'Disconnected',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFFE4F5FF),
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Chat details',
              onPressed: details,
              icon: const Icon(Icons.info_outline),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (c.demo) const DemoNotice(chat: true),
              if (s.requests.isNotEmpty)
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('${s.requests.length} join request(s) • Review'),
                ),
              Expanded(
                child: c.messages.isEmpty
                    ? const SingleChildScrollView(
                        child: EmptyState(
                          icon: Icons.waving_hand_outlined,
                          title: 'Say hello',
                          description: 'Send a message, photo or voice note.',
                        ),
                      )
                    : ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(16),
                        itemCount: c.messages.length,
                        itemBuilder: (context, i) {
                          final m = c.messages[c.messages.length - 1 - i];
                          final ink = m.isMine
                              ? colors.onPrimaryContainer
                              : colors.onSurface;
                          final bubble = Align(
                            alignment: m.isMine
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                              constraints: BoxConstraints(
                                maxWidth: MediaQuery.sizeOf(context).width * .8,
                              ),
                              decoration: BoxDecoration(
                                color: m.isMine
                                    ? colors.primaryContainer
                                    : colors.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Column(
                                crossAxisAlignment: m.isMine
                                    ? CrossAxisAlignment.end
                                    : CrossAxisAlignment.start,
                                children: [
                                  if (!m.isMine && c.isGroup)
                                    Text(
                                      m.author,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: colors.primary,
                                      ),
                                    ),
                                  if (m.attachment != null)
                                    InlineAttachment(
                                      key: ValueKey(m.id),
                                      state: s,
                                      asset: m.attachment!,
                                    )
                                  else
                                    SelectableText(
                                      m.text,
                                      style: TextStyle(
                                        color: ink,
                                        fontSize: 16,
                                      ),
                                    ),
                                  if (m.attachment != null &&
                                      m.status == MessageStatus.pending)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: LinearProgressIndicator(
                                        value: m.progress,
                                      ),
                                    ),
                                  const SizedBox(height: 5),
                                  Wrap(
                                    spacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (m.isMine &&
                                          m.attachment != null &&
                                          m.status == MessageStatus.pending)
                                        Text(
                                          'Sending ${(m.progress * 100).floor()}%',
                                          style: TextStyle(
                                            color: ink,
                                            fontSize: 11,
                                          ),
                                        ),
                                      Text(
                                        TimeOfDay.fromDateTime(
                                          m.sentAt,
                                        ).format(context),
                                        style: TextStyle(
                                          color: ink,
                                          fontSize: 11,
                                        ),
                                      ),
                                      if (m.isMine)
                                        MessageTicks(message: m, previewAge: i),
                                    ],
                                  ),
                                  if (m.status == MessageStatus.failed &&
                                      online)
                                    TextButton(
                                      onPressed: () =>
                                          s.send(c, m.text, retry: m),
                                      child: const Text('Retry'),
                                    ),
                                ],
                              ),
                            ),
                          );
                          if (m.isMine || m.seenHere || c.demo) return bubble;
                          return ReadOnScreen(
                            key: ValueKey(m.id),
                            state: s,
                            chat: c,
                            message: m,
                            child: bubble,
                          );
                        },
                      ),
              ),
              if (s.receiving != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      Text(
                        'Receiving file · ${(s.receiving! * 100).floor()}%',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      LinearProgressIndicator(value: s.receiving),
                    ],
                  ),
                ),
              if (!online)
                ListTile(
                  title: const Text('Reconnect from Nearby to send messages.'),
                  trailing: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Back'),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      MediaButton(state: s, chat: c),
                      Expanded(
                        child: TextField(
                          controller: input,
                          maxLength: 1000,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => send(),
                          decoration: InputDecoration(
                            hintText: 'Message',
                            counterText: '',
                            suffixIcon: MediaButton(
                              state: s,
                              chat: c,
                              camera: true,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: input,
                        builder: (_, v, _) => v.text.trim().isEmpty
                            ? MediaButton(state: s, chat: c, mic: true)
                            : IconButton.filled(
                                tooltip: c.demo
                                    ? 'Add preview message'
                                    : 'Send',
                                onPressed: send,
                                icon: const Icon(Icons.send_rounded),
                              ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class CreateGroupScreen extends StatefulWidget {
  const CreateGroupScreen({super.key, required this.state});
  final AppState state;
  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  final name = TextEditingController();
  final selected = <Peer>{};
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Create group')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (widget.state.demo) const DemoNotice(),
        const SizedBox(height: 24),
        TextField(
          controller: name,
          maxLength: 40,
          decoration: const InputDecoration(labelText: 'Group name'),
        ),
        const SizedBox(height: 16),
        Text(
          widget.state.demo
              ? 'Choose two or more sample people.'
              : 'Once you start hosting, friends can tap Find a chat to join. Approve up to six guests. Your phone relays messages while this group is open.',
        ),
        const SizedBox(height: 12),
        if (widget.state.demo)
          for (final peer in DemoTransport.peers)
            CheckboxListTile(
              title: Text(peer.name),
              value: selected.contains(peer),
              onChanged: (checked) => setState(() {
                checked == true ? selected.add(peer) : selected.remove(peer);
              }),
            ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () async {
            if (!widget.state.demo) {
              if (name.text.trim().isEmpty) {
                showError(context, 'Enter a group name.');
                return;
              }
              final startup = widget.state.start(
                hosting: true,
                group: name.text.trim(),
              );
              Navigator.pop(context);
              await startup;
              return;
            }
            try {
              final chat = widget.state.createGroup(
                name.text,
                selected.toList(),
              );
              Navigator.pop(context, chat);
            } catch (error) {
              showError(context, error);
            }
          },
          child: Text(
            widget.state.demo ? 'Create preview group' : 'Start hosting',
          ),
        ),
      ],
    ),
  );
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});
  final AppState state;
  Future<void> edit(BuildContext context) async {
    var avatar = state.avatar;
    var name = state.name;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Edit profile'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AvatarPicker(
                  value: avatar,
                  change: (v) => update(() => avatar = v),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: name,
                  onChanged: (v) => name = v,
                  maxLength: 40,
                  decoration: const InputDecoration(labelText: 'Your name'),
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
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        await state.setName(name, avatar);
      } catch (e) {
        if (context.mounted) {
          showError(context, e);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Card(
        child: ListTile(
          leading: CircleAvatar(child: Icon(faces[state.avatar])),
          title: Text(state.name),
          subtitle: const Text('Local profile'),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () => edit(context),
        ),
      ),
      SwitchListTile(
        title: const Text('Dark mode'),
        value: state.darkMode,
        secondary: const Icon(Icons.dark_mode_outlined),
        onChanged: state.setDarkMode,
      ),
      ListTile(
        leading: const Icon(Icons.bluetooth),
        title: const Text('Bluetooth setup'),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (ctx) => BluetoothSetupScreen(
              state: state,
              onContinue: () => Navigator.pop(ctx),
            ),
          ),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.phone_android_outlined),
        title: const Text('Chat storage'),
        subtitle: Text(state.demo ? 'This browser only' : 'This phone only'),
      ),
      ListTile(
        leading: const Icon(Icons.delete_outline),
        title: const Text('Clear chat history'),
        subtitle: Text(state.active ? 'Disconnect first' : 'This device only'),
        enabled: !state.active,
        onTap: () async {
          if (await confirm(
            context,
            'Clear history?',
            'Delete all chats from this device? This cannot be undone.',
            'Clear',
          )) {
            state.clearChats();
          }
        },
      ),
      const Divider(),
      ListTile(
        title: const Text('NearChat 0.6.0'),
        subtitle: Text(
          state.demo
              ? 'This preview stores sample chats in this browser.'
              : 'Chats stay on this phone. Firebase records only the local file path under an anonymous ID. There is no cloud backup.',
        ),
      ),
    ],
  );
}
