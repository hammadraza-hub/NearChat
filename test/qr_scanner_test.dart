import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:nearchat/services/contact_qr.dart';
import 'package:nearchat/ui/qr_connect_screen.dart';
import 'package:nearchat/ui/qr_scanner_screen.dart';

class _Camera extends MobileScannerPlatform {
  bool denied = false;
  final captures = StreamController<BarcodeCapture?>.broadcast();
  // Create the completion in the widget test's clock, when stop is called.
  Completer<void>? stopping;
  @override
  Stream<BarcodeCapture?> get barcodesStream => captures.stream;
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Widget buildCameraView() => const SizedBox.expand();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    if (denied) {
      throw const MobileScannerException(
        errorCode: MobileScannerErrorCode.permissionDenied,
      );
    }
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(480, 640),
    );
  }

  @override
  Future<void> stop() => (stopping ??= Completer<void>()).future;
  @override
  Future<void> dispose() async {}
  void scan(String value) =>
      captures.add(BarcodeCapture(barcodes: [Barcode(rawValue: value)]));
}

void main() {
  late _Camera camera;
  late MobileScannerPlatform previous;
  late List<String?> results;
  final valid = ContactQr(id: 'a' * 32, name: 'Ali').encode();
  setUp(() {
    previous = MobileScannerPlatform.instance;
    camera = _Camera();
    MobileScannerPlatform.instance = camera;
    results = [];
  });
  tearDown(() async {
    if (camera.stopping?.isCompleted == false) camera.stopping!.complete();
    await camera.captures.close();
    MobileScannerPlatform.instance = previous;
  });
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              results.add(
                await Navigator.push<String>(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) =>
                        const QrScannerScreen(validate: validateContactQr),
                  ),
                ),
              );
            },
            child: const Text('Open scanner'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open scanner'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'camera denial shows fallback without instructions to aim camera',
    (tester) async {
      camera.denied = true;
      await open(tester);
      expect(find.textContaining('Camera is unavailable'), findsOneWidget);
      expect(find.textContaining('Point the camera'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(results, [null]);
    },
  );
  testWidgets('reject unrelated QR and return only the first valid scan', (
    tester,
  ) async {
    await open(tester);
    expect(find.textContaining('Point the camera'), findsOneWidget);
    camera.scan('https://example.org');
    await tester.pumpAndSettle();
    expect(find.textContaining('Scan a NearChat contact'), findsOneWidget);
    camera.scan(valid);
    camera.scan(valid);
    await tester.pump();
    expect(camera.stopping, isNotNull);
    camera.stopping!.complete();
    await tester.pumpAndSettle();
    expect(results, [valid]);
  });
  testWidgets('back during camera shutdown does not pop the caller', (
    tester,
  ) async {
    await open(tester);
    camera.scan(valid);
    await tester.pump();
    await tester.pageBack();
    expect(camera.stopping, isNotNull);
    camera.stopping!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Open scanner'), findsOneWidget);
    expect(results, [null]);
  });
}
