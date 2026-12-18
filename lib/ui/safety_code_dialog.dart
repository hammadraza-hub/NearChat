import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/mesh_cipher.dart';
import '../services/mesh_handshake.dart';

/// Shows a one-time peer verification code. A session is returned only when
/// the user enters the matching code obtained from the intended peer.
class SafetyCodeDialog extends StatefulWidget {
  const SafetyCodeDialog({
    super.key,
    required this.peerName,
    required this.pending,
    this.verifyCode,
  });

  final String peerName;
  final PendingMeshSession pending;

  /// When supplied, the exchange installs the session only after verification.
  final MeshCipher Function(String code)? verifyCode;

  @override
  State<SafetyCodeDialog> createState() => _SafetyCodeDialogState();
}

class _SafetyCodeDialogState extends State<SafetyCodeDialog> {
  final _controller = TextEditingController();
  bool _error = false;
  bool _expired = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _verify() {
    final code = _controller.text.replaceAll(' ', '').toUpperCase();
    if (code != widget.pending.safetyCode) {
      setState(() => _error = true);
      return;
    }
    try {
      final session =
          widget.verifyCode?.call(code) ?? widget.pending.confirm(code);
      Navigator.of(context).pop<MeshCipher>(session);
    } catch (_) {
      setState(() => _expired = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.pending.safetyCode;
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
