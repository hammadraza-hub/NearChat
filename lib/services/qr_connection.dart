import 'dart:async';
import 'usage_analytics.dart';
import 'package:flutter/foundation.dart';
import '../domain/chat.dart';
import '../state/app_state.dart';
import 'contact_qr.dart';
import 'live_mesh.dart';
import 'mesh_handshake.dart';

enum QrConnectionStage { searching, verify, waiting, connected, failed }

/// Tracks one scanned contact without interrupting other chats or approving it.
class QrConnection extends ChangeNotifier {
  QrConnection(
    this.app,
    this.contact, {
    this.timeout = const Duration(seconds: 60),
  });
  final AppState app;
  final ContactQr contact;
  final Duration timeout;
  QrConnectionStage stage = QrConnectionStage.searching;
  String? error;
  Timer? _timer;
  bool _closed = false, _started = false, _working = false;
  LiveMesh? _session;
  bool _requested = false;
  PendingMeshSession? get pending => app.mesh?.codes[contact.id];
  Conversation? get chat => app.privateChatFor(contact.id);

  Future<void> start() async {
    if (_started || _closed) return;
    _started = true;
    app.analytics.event(UsageEvent.qrStarted);
    if (contact.id == app.identity) {
      _fail('This is your own QR code.');
      return;
    }
    if (app.isBlocked(contact.id)) {
      _fail('Unblock this contact before connecting.');
      return;
    }
    if (!app.relayAllowed) {
      _fail('Allow relay access before connecting.');
      return;
    }
    if (app.demo) {
      _fail('QR connections need Bluetooth on a supported phone.');
      return;
    }
    if (app.active && app.mesh == null) {
      _fail(
        'Disconnect the current legacy connection before using QR connect.',
      );
      return;
    }
    app.addListener(_changed);
    _timer = Timer(
      timeout,
      () => _fail(
        'Connection timed out. Keep both apps open and Bluetooth on, then retry.',
      ),
    );
    try {
      if (app.mesh == null) await app.startMesh();
      if (!_closed) await _advance();
    } catch (_) {
      _fail('Could not start Bluetooth. Check permissions and try again.');
    }
  }

  void _changed() {
    if (!_closed) unawaited(_advance());
  }

  void _set(QrConnectionStage next) {
    if (!_closed && stage != next) {
      if (next == QrConnectionStage.verify) {
        _timer?.cancel();
        _timer = Timer(
          const Duration(minutes: 2),
          () => _fail(
            'Verification expired. Go back and scan the contact again.',
          ),
        );
      }
      stage = next;
      if (next == QrConnectionStage.connected) {
        app.analytics.event(UsageEvent.qrConnected);
      } else if (next == QrConnectionStage.failed) {
        app.analytics.event(UsageEvent.qrFailed);
      }
      notifyListeners();
    }
  }

  void _fail(String message) {
    if (_closed) return;
    _timer?.cancel();
    error = message;
    _session?.clearPreferredPeer(contact.id);
    _set(QrConnectionStage.failed);
  }

  Future<void> _advance() async {
    if (_closed ||
        _working ||
        stage == QrConnectionStage.failed ||
        stage == QrConnectionStage.connected) {
      return;
    }
    _working = true;
    try {
      if (app.isBlocked(contact.id)) {
        _fail('This contact is blocked.');
        return;
      }
      final mesh = app.mesh;
      if (mesh == null) {
        if (!app.busy) {
          _fail(app.error ?? 'Bluetooth session stopped. Try again.');
        }
        return;
      }
      if (!identical(mesh, _session)) {
        _session = mesh;
        _requested = false;
        mesh.preferPeer(contact.id, hint: contact.hint);
      }
      if (mesh.verified(contact.id) && chat != null) {
        _timer?.cancel();
        mesh.clearPreferredPeer(contact.id);
        _set(QrConnectionStage.connected);
      } else if (mesh.codes.containsKey(contact.id)) {
        _set(QrConnectionStage.verify);
      } else if (!mesh.paths.containsKey(contact.id)) {
        _requested = false;
        _set(QrConnectionStage.searching);
      } else {
        _set(QrConnectionStage.waiting);
        if (!_requested && !mesh.verifying(contact.id)) {
          _requested = true;
          await mesh.verify(contact.id);
          if (!_closed && mesh.codes.containsKey(contact.id)) {
            _set(QrConnectionStage.verify);
          }
        }
      }
    } finally {
      _working = false;
    }
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    app.removeListener(_changed);
    _session?.clearPreferredPeer(contact.id);
    super.dispose();
  }
}
