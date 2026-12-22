import 'dart:async';
import 'usage_analytics.dart';
import 'package:flutter/foundation.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Platform calls are kept separate so lifecycle behavior can be tested offline.
class AppStore {
  static const appStoreId = String.fromEnvironment('APP_STORE_ID');
  bool get supportsUpdates =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get supportsReviews =>
      supportsUpdates ||
      (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.iOS &&
          appStoreId.isNotEmpty);
  Future<void> review() => InAppReview.instance.openStoreListing(
    appStoreId: appStoreId.isEmpty ? null : appStoreId,
  );
  Future<AppUpdateInfo> check() => InAppUpdate.checkForUpdate();
  Stream<InstallStatus> get installs => InAppUpdate.installUpdateListener;
  Future<AppUpdateResult> download() => InAppUpdate.startFlexibleUpdate();
  Future<AppUpdateResult> immediate() => InAppUpdate.performImmediateUpdate();
  Future<void> install() => InAppUpdate.completeFlexibleUpdate();
}

enum UpdateStage {
  idle,
  checking,
  current,
  available,
  downloading,
  ready,
  installing,
  failed,
}

class AppEngagement extends ChangeNotifier {
  AppEngagement(this.preferences, {AppStore? store, this.analytics})
    : store = store ?? AppStore();
  final SharedPreferences preferences;
  final AppStore store;
  final UsageAnalytics? analytics;
  static const launchesKey = 'engagement.launches.v1';
  static const reviewShownKey = 'engagement.reviewShown.v1';
  Future<void>? _launch;
  bool _recorded = false, _claimed = false, _disposed = false;
  bool _checking = false, _acting = false, _reviewing = false;
  bool _autoChecked = false;
  DateTime? _checkedAt;
  StreamSubscription<InstallStatus>? _subscription;
  Timer? _recheck;
  final _cancelWaits = <VoidCallback>{};
  AppUpdateInfo? info;
  UpdateStage stage = UpdateStage.idle;
  String? updateError;
  bool get busy => _checking || _acting;
  bool get reviewDue =>
      _recorded &&
      store.supportsReviews &&
      !_claimed &&
      (preferences.getInt(launchesKey) ?? 0) >= 2 &&
      preferences.getBool(reviewShownKey) != true;

  /// Called once by main's loader, never on rebuild or foreground resume.
  Future<void> recordLaunch() => _launch ??= _recordLaunch();
  Future<void> _recordLaunch() async {
    try {
      final count = (preferences.getInt(launchesKey) ?? 0).clamp(0, 2);
      _recorded = await preferences.setInt(
        launchesKey,
        (count + 1).clamp(0, 2),
      );
    } catch (_) {
      // A review prompt must never prevent offline startup.
    }
  }

  Future<bool> claimReview() async {
    if (!reviewDue || _disposed) return false;
    _claimed = true;
    try {
      return await preferences.setBool(reviewShownKey, true) && !_disposed;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openReview() async {
    if (_disposed || _reviewing || !store.supportsReviews) return false;
    _reviewing = true;
    try {
      await store.review();
      analytics?.event(UsageEvent.reviewOpened);
      return true;
    } catch (_) {
      return false;
    } finally {
      _reviewing = false;
    }
  }

  void _set(UpdateStage value) {
    if (_disposed) return;
    if (stage != value) {
      final event = switch (value) {
        UpdateStage.available => UsageEvent.updateAvailable,
        UpdateStage.ready => UsageEvent.updateDownloaded,
        UpdateStage.failed => UsageEvent.updateFailed,
        _ => null,
      };
      if (event != null) analytics?.event(event);
    }
    stage = value;
    _recheck?.cancel();
    if (value == UpdateStage.downloading) {
      // A download restored after process death may have no native listener yet.
      _recheck = Timer(const Duration(seconds: 20), () {
        if (!_acting) unawaited(check());
      });
    }
    notifyListeners();
  }

  Future<T> _timed<T>(Future<T> operation) {
    final result = Completer<T>();
    late final Timer timer;
    late final VoidCallback cancel;
    void finish() {
      timer.cancel();
      _cancelWaits.remove(cancel);
    }

    cancel = () {
      finish();
      if (!result.isCompleted) result.completeError(StateError('Disposed'));
    };
    timer = Timer(const Duration(seconds: 15), () {
      finish();
      if (!result.isCompleted) {
        result.completeError(TimeoutException('Store timed out'));
      }
    });
    _cancelWaits.add(cancel);
    operation.then(
      (value) {
        finish();
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        finish();
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    return result.future;
  }

  Future<void> check({bool automatic = false, bool resumed = false}) async {
    if (_disposed || !store.supportsUpdates || busy) return;
    if (automatic && _autoChecked && !resumed) return;
    if (automatic &&
        resumed &&
        _checkedAt != null &&
        DateTime.now().difference(_checkedAt!) < const Duration(seconds: 30)) {
      return;
    }
    _autoChecked = true;
    _checking = true;
    _checkedAt = DateTime.now();
    updateError = null;
    final previous = stage;
    _set(UpdateStage.checking);
    try {
      _subscription ??= store.installs.listen(_installState, onError: (_) {});
      info = await _timed(store.check());
      if (_disposed) return;
      _applyInfo(info!);
    } catch (_) {
      updateError =
          'Could not check Google Play. Check your internet connection and make sure this app was installed from Google Play.';
      _set(
        previous == UpdateStage.ready || previous == UpdateStage.downloading
            ? previous
            : UpdateStage.failed,
      );
    } finally {
      _checking = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _applyInfo(AppUpdateInfo value) {
    if (value.installStatus == InstallStatus.downloaded) {
      _set(UpdateStage.ready);
    } else if (value.installStatus == InstallStatus.downloading ||
        value.installStatus == InstallStatus.pending) {
      _set(UpdateStage.downloading);
    } else if (value.installStatus == InstallStatus.installing) {
      _set(UpdateStage.installing);
    } else if (value.updateAvailability == UpdateAvailability.updateAvailable ||
        value.updateAvailability ==
            UpdateAvailability.developerTriggeredUpdateInProgress) {
      _set(UpdateStage.available);
    } else if (value.updateAvailability ==
        UpdateAvailability.updateNotAvailable) {
      _set(UpdateStage.current);
    } else {
      updateError =
          'Google Play could not determine update availability. Try again later.';
      _set(UpdateStage.failed);
    }
  }

  void _installState(InstallStatus status) {
    switch (status) {
      case InstallStatus.downloaded:
        _set(UpdateStage.ready);
      case InstallStatus.pending:
      case InstallStatus.downloading:
        _set(UpdateStage.downloading);
      case InstallStatus.installing:
        _set(UpdateStage.installing);
      case InstallStatus.installed:
        _set(UpdateStage.current);
      case InstallStatus.canceled:
        _set(UpdateStage.available);
      case InstallStatus.failed:
        updateError =
            'Update download failed. You can try again from Settings.';
        _set(UpdateStage.failed);
      case InstallStatus.unknown:
        break;
    }
  }

  bool get needsImmediate =>
      info != null &&
      (info!.updateAvailability ==
              UpdateAvailability.developerTriggeredUpdateInProgress ||
          !info!.flexibleUpdateAllowed);

  Future<void> startUpdate({required bool allowImmediate}) async {
    if (_disposed || busy || !store.supportsUpdates) return;
    // Refresh Play's single-use update info before every attempt.
    await check();
    if (_disposed || busy || stage != UpdateStage.available) return;
    final current = info!;
    final immediate = needsImmediate;
    if (immediate && !allowImmediate) return;
    if (immediate &&
        !current.immediateUpdateAllowed &&
        current.updateAvailability !=
            UpdateAvailability.developerTriggeredUpdateInProgress) {
      updateError =
          'Google Play cannot start this update yet. Try again later.';
      _set(UpdateStage.failed);
      return;
    }
    _acting = true;
    _set(immediate ? UpdateStage.installing : UpdateStage.downloading);
    analytics?.event(
      immediate
          ? UsageEvent.updateInstallRequested
          : UsageEvent.updateDownloadStarted,
    );
    try {
      final result = await (immediate ? store.immediate() : store.download());
      if (_disposed) return;
      if (result == AppUpdateResult.userDeniedUpdate) {
        _set(UpdateStage.available);
      } else if (result == AppUpdateResult.inAppUpdateFailed) {
        throw StateError('Update failed');
      } else {
        _set(immediate ? UpdateStage.current : UpdateStage.ready);
      }
    } catch (_) {
      updateError =
          'Update could not finish. Your chats are still available; try again later.';
      _set(UpdateStage.failed);
    } finally {
      _acting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> installUpdate() async {
    if (_disposed || busy || stage != UpdateStage.ready) return;
    analytics?.event(UsageEvent.updateInstallRequested);
    _acting = true;
    _set(UpdateStage.installing);
    try {
      await _timed(store.install());
    } catch (_) {
      updateError =
          'Could not restart to install. Try again when you are ready.';
      _set(UpdateStage.ready);
    } finally {
      _acting = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _recheck?.cancel();
    for (final cancel in _cancelWaits.toList()) {
      cancel();
    }
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
