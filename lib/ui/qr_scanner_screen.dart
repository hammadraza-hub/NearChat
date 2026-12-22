import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({
    super.key,
    required this.validate,
    this.title = 'Scan contact QR',
  });
  final String title;
  final String? Function(String value) validate;
  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final camera = MobileScannerController(
    formats: [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.normal,
  );
  bool accepted = false;
  String? error;
  Future<void> detected(BarcodeCapture result) async {
    if (accepted || !mounted) return;
    for (final code in result.barcodes) {
      final raw = code.rawValue;
      if (raw == null) continue;
      final message = widget.validate(raw);
      if (message != null) {
        if (message != error) setState(() => error = message);
        continue;
      }
      accepted = true;
      try {
        await camera.stop();
      } catch (_) {
        /* dispose also releases the camera. */
      }
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, raw);
      }
      return;
    }
  }

  @override
  void dispose() {
    unawaited(camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: camera,
              onDetect: detected,
              useAppLifecycleState: true,
              errorBuilder: (_, _) => const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Camera is unavailable. Allow Camera in app permissions and reopen the scanner. You can also paste a contact code or enter the safety code manually.',
                  ),
                ),
              ),
            ),
          ),
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: camera,
            builder: (_, state, _) => state.isRunning && state.error == null
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      error ??
                          'Point the camera at the QR shown on the other phone.',
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    ),
  );
}
