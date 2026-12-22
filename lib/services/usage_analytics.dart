import 'dart:async';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_runtime.dart';

/// Fixed events only: this API cannot accept messages, identities or error text.
enum UsageEvent {
  appStarted('nc_app_started'),
  homeViewed('nc_home_viewed'),
  nearbyViewed('nc_nearby_viewed'),
  settingsViewed('nc_settings_viewed'),
  chatOpened('nc_chat_opened'),
  qrStarted('nc_qr_started'),
  qrConnected('nc_qr_connected'),
  qrFailed('nc_qr_failed'),
  relayEnabled('nc_relay_enabled'),
  relayDisabled('nc_relay_disabled'),
  meshStarted('nc_mesh_started'),
  meshStartFailed('nc_mesh_start_failed'),
  peerConnected('nc_peer_connected'),
  relayPeerConnected('nc_relay_peer_connected'),
  peerDisconnected('nc_peer_disconnected'),
  bluetoothStarted('nc_bluetooth_started'),
  bluetoothStartFailed('nc_bluetooth_start_failed'),
  reconnectAttempt('nc_reconnect_attempt'),
  reconnectConnected('nc_reconnect_connected'),
  reviewPromptShown('nc_review_prompt_shown'),
  reviewOpened('nc_review_opened'),
  updateAvailable('nc_update_available'),
  updateDownloadStarted('nc_update_download_started'),
  updateDownloaded('nc_update_downloaded'),
  updateInstallRequested('nc_update_install_requested'),
  updateFailed('nc_update_failed');

  const UsageEvent(this.eventName);
  final String eventName;
}

class AnalyticsSink {
  bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  Future<void> configure(bool enabled) async {
    await FirebaseRuntime.initialize();
    final sdk = FirebaseAnalytics.instance;
    // Start disabled while changing consent, including on restoration.
    await sdk.setAnalyticsCollectionEnabled(false);
    await sdk.setConsent(
      analyticsStorageConsentGranted: enabled,
      adStorageConsentGranted: false,
      adUserDataConsentGranted: false,
      adPersonalizationSignalsConsentGranted: false,
    );
    if (!enabled) await sdk.resetAnalyticsData();
    await sdk.setAnalyticsCollectionEnabled(enabled);
  }

  Future<void> event(UsageEvent value) =>
      FirebaseAnalytics.instance.logEvent(name: value.eventName);
}

class UsageAnalytics extends ChangeNotifier {
  UsageAnalytics(this.preferences, {AnalyticsSink? sink})
    : sink = sink ?? AnalyticsSink(),
      enabled = preferences.getBool(preferenceKey) ?? false;
  static const preferenceKey = 'privacy.usageAnalytics.v1';
  final SharedPreferences preferences;
  final AnalyticsSink sink;
  bool enabled, saving = false;
  bool _ready = false, _closed = false, _initialized = false;
  int _epoch = 0, _queued = 0;
  Future<void> _tail = Future.value();

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.catchError((Object _) {});
    return next;
  }

  /// Best effort; no network or SDK failure can prevent chat startup.
  Future<void> initialize() async {
    if (_initialized || _closed || !sink.supported) return;
    _initialized = true;
    final epoch = _epoch;
    await _enqueue(() async {
      if (_closed || epoch != _epoch) return;
      try {
        await sink.configure(enabled);
        _ready = enabled && !_closed && epoch == _epoch;
      } catch (_) {
        _ready = false;
      }
    });
    if (!_closed && epoch == _epoch && _ready) event(UsageEvent.appStarted);
  }

  Future<bool> setEnabled(bool value) async {
    if (_closed || saving || !sink.supported) return false;
    saving = true;
    final epoch = ++_epoch;
    _ready =
        false; // Drops queued events immediately, especially on withdrawal.
    notifyListeners();
    try {
      if (!value) {
        // Persist withdrawal even when the SDK is unavailable, and stop
        // collection even if preferences fail. Report either failure to the UI.
        enabled = false;
        final results = await Future.wait<bool>([
          _enqueue(() => sink.configure(false)).then((_) => true),
          preferences.setBool(preferenceKey, false),
        ]);
        return results.every((ok) => ok);
      }
      if (!await preferences.setBool(preferenceKey, true)) {
        throw StateError('Could not save analytics choice');
      }
      await _enqueue(() => sink.configure(true));
      enabled = true;
      _ready = !_closed && epoch == _epoch;
      return true;
    } catch (_) {
      // Keep a failed enable from silently becoming active after restart.
      if (value) {
        enabled = false;
        try {
          await preferences.setBool(preferenceKey, false);
        } catch (_) {}
        try {
          await _enqueue(() => sink.configure(false));
        } catch (_) {}
      }
      return false;
    } finally {
      saving = false;
      if (!_closed) notifyListeners();
    }
  }

  void event(UsageEvent value) {
    if (!enabled || !_ready || _closed || _queued >= 32) return;
    final epoch = _epoch;
    _queued++;
    unawaited(
      _enqueue(() async {
        try {
          if (enabled && _ready && !_closed && epoch == _epoch) {
            await sink.event(value);
          }
        } catch (_) {
          // Telemetry is never part of the success/failure of chat operations.
        } finally {
          _queued--;
        }
      }),
    );
  }

  @override
  void dispose() {
    _closed = true;
    _epoch++;
    super.dispose();
  }
}
