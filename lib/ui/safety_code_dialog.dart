import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/mesh_cipher.dart';
import '../services/mesh_handshake.dart';
import '../services/contact_qr.dart';
import 'qr_scanner_screen.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Shows a one-time peer verification code. A session is returned only when
/// the user enters the matching code obtained from the intended peer.
class SafetyCodeDialog extends StatefulWidget {
  const SafetyCodeDialog({
    super.key,
    required this.peerName,
    required this.pending,
    this.verifyCode,
    this.scanCode,
  });

  final String peerName;
  final PendingMeshSession pending;

  /// When supplied, the exchange installs the session only after verification.
  final MeshCipher Function(String code)? verifyCode;
  final Future<String?> Function(BuildContext context)? scanCode;

  @override
  State<SafetyCodeDialog> createState() => _SafetyCodeDialogState();
}

class _SafetyCodeDialogState extends State<SafetyCodeDialog> {
  final _controller = TextEditingController();
  bool _error = false;
  bool _expired = false;
  bool _scanning = false;
  MeshCipher? _verifiedSession;

  Future<void> _scan() async {
    if (_scanning || _expired) return;
    setState(() => _scanning = true);
    final raw = widget.scanCode != null
        ? await widget.scanCode!(context)
        : await Navigator.push<String>(
            context,
            MaterialPageRoute(
              builder: (_) => QrScannerScreen(
                title: 'Scan safety QR',
                validate: (value) {
                  try {
                    final code = SafetyQr.parse(value);
                    return code == widget.pending.safetyCode
                        ? null
                        : 'Safety codes do not match. Do not verify this connection.';
                  } on FormatException catch (e) {
                    return e.message;
                  }
                },
              ),
            ),
          );
    if (!mounted) return;
    setState(() => _scanning = false);
    if (raw != null) {
      try {
        _controller.text = SafetyQr.parse(raw);
        _verify(keepOpen: true);
      } on FormatException {
        setState(() => _error = true);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _verify({bool keepOpen = false}) {
    final code = _controller.text.replaceAll(' ', '').toUpperCase();
    if (code != widget.pending.safetyCode) {
      setState(() => _error = true);
      return;
    }
    try {
      final session =
          widget.verifyCode?.call(code) ?? widget.pending.confirm(code);
      if (keepOpen) {
        setState(() => _verifiedSession = session);
      } else {
        Navigator.of(context).pop<MeshCipher>(session);
      }
    } catch (_) {
      setState(() => _expired = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.pending.safetyCode;
    if (_verifiedSession != null) {
      return AlertDialog(
        title: const Text('Verified on this phone'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Now let ${widget.peerName} scan this safety QR on their phone to finish verification.',
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: 200,
                height: 200,
                child: QrImageView(
                  data: SafetyQr.encode(code),
                  size: 200,
                  padding: const EdgeInsets.all(16),
                  backgroundColor: Colors.white,
                  semanticsLabel: 'Safety verification QR',
                ),
              ),
              const SizedBox(height: 12),
              const Text('Keep this open until the other phone has verified.'),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context, _verifiedSession),
            child: const Text('Done'),
          ),
        ],
      );
    }
    final formatted = [
      for (int i = 0; i < code.length; i += 4) code.substring(i, i + 4),
    ].join(' ');
    return AlertDialog(
      title: const Text('Verify safety code'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Compare this code with ${widget.peerName} in person or over a trusted call.',
            ),
            const SizedBox(height: 12),
            SelectableText(
              formatted,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            const Text(
              'Enter the code shown on their phone. Do not confirm if the codes differ.',
            ),
            TextField(
              controller: _controller,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F ]')),
                LengthLimitingTextInputFormatter(24),
              ],
              decoration: InputDecoration(
                labelText: 'Their safety code',
                errorText: _expired
                    ? 'Code expired. Reopen verification.'
                    : _error
                    ? 'The codes do not match.'
                    : null,
              ),
              onChanged: (_) {
                if (_error) setState(() => _error = false);
              },
              onSubmitted: (_) => _verify(),
            ),
            OutlinedButton.icon(
              onPressed: _expired || _scanning ? null : _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan safety QR'),
            ),
            ExpansionTile(
              title: const Text('Show my safety QR'),
              children: [
                SizedBox(
                  width: 200,
                  height: 200,
                  child: QrImageView(
                    data: SafetyQr.encode(code),
                    size: 200,
                    padding: const EdgeInsets.all(16),
                    backgroundColor: Colors.white,
                    semanticsLabel: 'Safety verification QR',
                  ),
                ),
                const Text(
                  'Show this to your chat partner. Each phone must verify the other.',
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _expired ? null : _verify,
          child: const Text('Verify'),
        ),
      ],
    );
  }
}
