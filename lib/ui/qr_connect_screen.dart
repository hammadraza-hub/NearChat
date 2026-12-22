import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../domain/chat.dart';
import '../services/chat_transport.dart';
import '../services/contact_qr.dart';
import '../services/qr_connection.dart';
import '../state/app_state.dart';
import 'qr_scanner_screen.dart';
import '../services/pairings.dart';

String? validateContactQr(String value) {
  try {
    ContactQr.parse(value);
    return null;
  } on FormatException catch (e) {
    return e.message;
  }
}

class QrActions extends StatelessWidget {
  const QrActions({super.key, required this.state, required this.open});
  final AppState state;
  final ValueChanged<Conversation> open;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.qr_code_scanner),
    label: const Text('Connect via QR'),
    onPressed: () async {
      final chat = await Navigator.push<Conversation>(
        context,
        MaterialPageRoute(builder: (_) => QrConnectScreen(state: state)),
      );
      if (chat != null && context.mounted) open(chat);
    },
  );
}

class QrConnectScreen extends StatefulWidget {
  const QrConnectScreen({super.key, required this.state, this.target});
  final Peer? target;
  final AppState state;
  @override
  State<QrConnectScreen> createState() => _QrConnectScreenState();
}

class _QrConnectScreenState extends State<QrConnectScreen> {
  String? error;
  bool opening = false;
  late ChatInvite invite;
  Timer? expiry;

  @override
  void initState() {
    super.initState();
    _issue();
  }

  void _issue() {
    expiry?.cancel();
    invite = ChatInvite(onlyPeer: widget.target?.id);
    widget.state.pairings.invitation = invite;
    expiry = Timer(ChatInvite.lifetime, () {
      if (mounted) setState(_revoke);
    });
  }

  void _revoke() {
    if (widget.state.pairings.invitation == invite) {
      widget.state.pairings.invitation = null;
    }
  }

  @override
  void dispose() {
    expiry?.cancel();
    _revoke();
    super.dispose();
  }

  Future<void> connect(String raw) async {
    if (opening) return;
    late final ContactQr contact;
    try {
      contact = ContactQr.parse(raw);
      if (widget.target != null && widget.target!.id != contact.id) {
        throw const FormatException('This QR belongs to a different contact.');
      }
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    setState(() {
      _revoke();
      opening = true;
      error = null;
    });
    final chat = await Navigator.push<Conversation>(
      context,
      MaterialPageRoute(
        builder: (_) => QrContactScreen(state: widget.state, contact: contact),
      ),
    );
    if (!mounted) return;
    setState(() {
      opening = false;
      if (chat == null) _issue();
    });
    if (chat != null) Navigator.pop(context, chat);
  }

  Future<void> scan() async {
    setState(_revoke);
    final raw = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => QrScannerScreen(validate: validateContactQr),
      ),
    );
    if (!mounted) return;
    if (raw != null) await connect(raw);
    if (mounted && !opening && ModalRoute.of(context)?.isCurrent == true) {
      setState(_issue);
    }
  }

  Future<void> paste() async {
    setState(_revoke);
    final input = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste contact code'),
        content: TextField(
          controller: input,
          maxLength: 1024,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'NearChat contact code'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input.text),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    // Allow the dialog's exit animation to release its text field first.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
    if (result != null && mounted) await connect(result);
    if (mounted && !opening && ModalRoute.of(context)?.isCurrent == true) {
      setState(_issue);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.state,
    builder: (context, _) {
      final app = widget.state;
      final hint = app.mesh != null && app.radio is BluetoothRadio
          ? (app.radio as BluetoothRadio).discoveryHint
          : null;
      final current = app.pairings.invitation == invite && !invite.expired;
      final peer = invite.claimedBy;
      final chat = peer != null && app.mesh?.verified(peer) == true
          ? app.privateChatFor(peer)
          : null;
      final code = ContactQr(
        invite: invite.token,
        id: app.identity,
        name: app.name.isEmpty ? 'NearChat user' : app.name,
        hint: hint,
      ).encode();
      return Scaffold(
        appBar: AppBar(
          title: Text(
            widget.target == null
                ? 'Connect via QR'
                : 'Chat with ${widget.target!.name}',
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'My QR · ${app.name}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (app.pairings.locked)
              const Text(
                'Unlock your phone and reopen NearChat to access contacts.',
              )
            else if (chat != null)
              FilledButton(
                onPressed: () => Navigator.pop(context, chat),
                child: const Text('Open chat'),
              )
            else if (!current)
              OutlinedButton(
                onPressed: () => setState(_issue),
                child: const Text('Show new QR'),
              )
            else ...[
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: ColoredBox(
                    color: Colors.white,
                    child: QrImageView(
                      data: code,
                      size: 240,
                      padding: const EdgeInsets.all(18),
                      backgroundColor: Colors.white,
                      semanticsLabel: 'NearChat contact QR for ${app.name}',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Private QR · one use · 2 minutes. Show only to your contact. Keep this page open.',
                textAlign: TextAlign.center,
              ),
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: code));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Contact code copied')),
                    );
                  }
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copy contact code'),
              ),
            ],
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            FilledButton.icon(
              onPressed: opening || app.demo ? null : scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan QR'),
            ),
            OutlinedButton(
              onPressed: opening ? null : paste,
              child: const Text('Paste contact code'),
            ),
            if (!app.active && !app.busy && !app.demo)
              TextButton(
                onPressed: app.startMesh,
                child: const Text('Start Bluetooth chat'),
              ),
            const Text(
              'One person scans, the other shows their QR. Saved contacts reconnect automatically when Bluetooth is available.',
            ),
          ],
        ),
      );
    },
  );
}

class QrContactScreen extends StatefulWidget {
  const QrContactScreen({
    super.key,
    required this.state,
    required this.contact,
  });
  final AppState state;
  final ContactQr contact;
  @override
  State<QrContactScreen> createState() => _QrContactScreenState();
}

class _QrContactScreenState extends State<QrContactScreen> {
  late QrConnection connection;
  @override
  void initState() {
    super.initState();
    _create();
  }

  void _create() {
    connection = QrConnection(widget.state, widget.contact);
    unawaited(connection.start());
  }

  @override
  void dispose() {
    connection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: connection,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('Connect to contact')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(Icons.person_outline, size: 64),
          Text(
            widget.contact.name,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 24),
          Text(switch (connection.stage) {
            QrConnectionStage.searching =>
              'Looking for this contact over Bluetooth or a nearby relay…',
            QrConnectionStage.waiting =>
              'Connecting privately… Keep the QR open on the other phone.',
            QrConnectionStage.connected => 'Connected.',
            QrConnectionStage.failed =>
              connection.error ?? 'Could not connect.',
          }, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          if (connection.stage == QrConnectionStage.searching ||
              connection.stage == QrConnectionStage.waiting)
            const LinearProgressIndicator(),
          if (connection.stage == QrConnectionStage.connected)
            FilledButton(
              onPressed: () => Navigator.pop(context, connection.chat),
              child: const Text('Open chat'),
            ),
          if (connection.stage == QrConnectionStage.failed)
            FilledButton(
              onPressed: () {
                connection.dispose();
                setState(_create);
              },
              child: const Text('Try again'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Back'),
          ),
        ],
      ),
    ),
  );
}
