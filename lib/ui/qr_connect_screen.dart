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
import 'safety_code_dialog.dart';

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
  const QrConnectScreen({super.key, required this.state});
  final AppState state;
  @override
  State<QrConnectScreen> createState() => _QrConnectScreenState();
}

class _QrConnectScreenState extends State<QrConnectScreen> {
  String? error;
  bool opening = false;
  Future<void> connect(String raw) async {
    if (opening) return;
    late final ContactQr contact;
    try {
      contact = ContactQr.parse(raw);
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    setState(() {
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
    setState(() => opening = false);
    if (chat != null) Navigator.pop(context, chat);
  }

  Future<void> scan() async {
    final raw = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => QrScannerScreen(validate: validateContactQr),
      ),
    );
    if (raw != null && mounted) await connect(raw);
  }

  Future<void> paste() async {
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
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.state,
    builder: (context, _) {
      final app = widget.state;
      final hint = app.mesh != null && app.radio is BluetoothRadio
          ? (app.radio as BluetoothRadio).discoveryHint
          : null;
      final code = ContactQr(
        id: app.identity,
        name: app.name.isEmpty ? 'NearChat user' : app.name,
        hint: hint,
      ).encode();
      return Scaffold(
        appBar: AppBar(title: const Text('Connect via QR')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'My QR · ${app.name}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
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
              'This QR belongs to this phone profile. Show it to the person you want to chat with. Clearing app data or reinstalling creates a new identity.',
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
              'Keep Bluetooth on and both apps running. Scanning selects the contact; compare or scan safety codes on both phones before messaging.',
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
  bool showingCode = false;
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

  Future<void> verify() async {
    final pending = connection.pending, mesh = widget.state.mesh;
    if (pending == null || mesh == null || showingCode) return;
    setState(() => showingCode = true);
    await showDialog(
      context: context,
      builder: (_) => SafetyCodeDialog(
        peerName: widget.contact.name,
        pending: pending,
        verifyCode: (code) => mesh.confirm(widget.contact.id, pending, code),
      ),
    );
    if (mounted) setState(() => showingCode = false);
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
            QrConnectionStage.verify =>
              'Contact found. Verify safety codes on both phones.',
            QrConnectionStage.waiting =>
              'Waiting for the other phone. Open Nearby and verify the safety code there.',
            QrConnectionStage.connected => 'Connected and verified.',
            QrConnectionStage.failed =>
              connection.error ?? 'Could not connect.',
          }, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          if (connection.stage == QrConnectionStage.searching ||
              connection.stage == QrConnectionStage.waiting)
            const LinearProgressIndicator(),
          if (connection.stage == QrConnectionStage.verify)
            FilledButton(
              onPressed: showingCode ? null : verify,
              child: const Text('Verify safety code'),
            ),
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
