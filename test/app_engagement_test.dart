import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/services/app_engagement.dart';

AppUpdateInfo updateInfo({
  UpdateAvailability availability = UpdateAvailability.updateAvailable,
  InstallStatus status = InstallStatus.unknown,
  bool flexible = true,
}) => AppUpdateInfo(
  updateAvailability: availability,
  immediateUpdateAllowed: true,
  immediateAllowedPreconditions: null,
  flexibleUpdateAllowed: flexible,
  flexibleAllowedPreconditions: null,
  availableVersionCode: 23,
  installStatus: status,
  packageName: 'com.bluetoothchat.offline',
  clientVersionStalenessDays: 1,
  updatePriority: 0,
);

class FakeStore extends AppStore {
  bool supported = true,
      failCheck = false,
      failReview = false,
      failInstall = false;
  int checks = 0, reviews = 0, downloads = 0, immediates = 0, installsCount = 0;
  AppUpdateInfo value = updateInfo();
  AppUpdateResult result = AppUpdateResult.success;
  Completer<AppUpdateResult>? downloadResult;
  Completer<AppUpdateInfo>? checkResult;
  final events = StreamController<InstallStatus>.broadcast();
  @override
  bool get supportsUpdates => supported;
  @override
  bool get supportsReviews => supported;
  @override
  Stream<InstallStatus> get installs => events.stream;
  @override
  Future<void> review() async {
    reviews++;
    if (failReview) throw StateError('No store');
  }

  @override
  Future<AppUpdateInfo> check() async {
    checks++;
    if (failCheck) throw StateError('Offline');
    return checkResult == null ? value : await checkResult!.future;
  }

  @override
  Future<AppUpdateResult> download() async {
    downloads++;
    return downloadResult == null ? result : await downloadResult!.future;
  }

  @override
  Future<AppUpdateResult> immediate() async {
    immediates++;
    return result;
  }

  @override
  Future<void> install() async {
    installsCount++;
    if (failInstall) throw StateError('Install failed');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late FakeStore store;
  late AppEngagement engagement;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = FakeStore();
    engagement = AppEngagement(prefs, store: store);
  });
  tearDown(() async {
    engagement.dispose();
    await store.events.close();
  });

  test(
    'only second fresh launch is eligible, then prompt is persisted once',
    () async {
      await engagement.recordLaunch();
      await engagement.recordLaunch();
      expect(prefs.getInt(AppEngagement.launchesKey), 1);
      expect(engagement.reviewDue, false);
      engagement.dispose();
      engagement = AppEngagement(prefs, store: store);
      await engagement.recordLaunch();
      expect(engagement.reviewDue, true);
      expect(await engagement.claimReview(), true);
      expect(await engagement.claimReview(), false);
      engagement.dispose();
      engagement = AppEngagement(prefs, store: store);
      await engagement.recordLaunch();
      expect(engagement.reviewDue, false);
      expect(await engagement.openReview(), true);
      expect(store.reviews, 1);
    },
  );

  test(
    'unavailable store and review failures do not throw or block startup',
    () async {
      store.supported = false;
      await engagement.recordLaunch();
      await engagement.check();
      expect(store.checks, 0);
      expect(await engagement.openReview(), false);
      store.supported = true;
      store.failReview = true;
      expect(await engagement.openReview(), false);
      store.failCheck = true;
      await engagement.check();
      expect(engagement.stage, UpdateStage.failed);
      expect(engagement.busy, false);
      expect(engagement.updateError, contains('Google Play'));
    },
  );

  test(
    'automatic checks are deduplicated but manual retry remains available',
    () async {
      store.value = updateInfo(
        availability: UpdateAvailability.updateNotAvailable,
      );
      await engagement.check(automatic: true);
      await engagement.check(automatic: true);
      await engagement.check(automatic: true, resumed: true);
      expect(store.checks, 1);
      expect(engagement.stage, UpdateStage.current);
      await engagement.check();
      expect(store.checks, 2);
    },
  );

  test(
    'download finishes without auto-install and rejects duplicate starts',
    () async {
      store.downloadResult = Completer<AppUpdateResult>();
      final pending = engagement.startUpdate(allowImmediate: false);
      await Future<void>.delayed(Duration.zero);
      expect(engagement.stage, UpdateStage.downloading);
      await engagement.startUpdate(allowImmediate: false);
      expect(store.downloads, 1);
      store.events.add(InstallStatus.downloaded);
      store.downloadResult!.complete(AppUpdateResult.success);
      await pending;
      expect(engagement.stage, UpdateStage.ready);
      expect(store.installsCount, 0);
      await engagement.installUpdate();
      expect(store.installsCount, 1);
    },
  );

  test(
    'cancel and failure allow another update attempt with fresh Play info',
    () async {
      store.result = AppUpdateResult.userDeniedUpdate;
      await engagement.startUpdate(allowImmediate: false);
      expect(engagement.stage, UpdateStage.available);
      store.result = AppUpdateResult.inAppUpdateFailed;
      await engagement.startUpdate(allowImmediate: false);
      expect(engagement.stage, UpdateStage.failed);
      expect(engagement.busy, false);
      store.result = AppUpdateResult.success;
      await engagement.startUpdate(allowImmediate: false);
      expect(engagement.stage, UpdateStage.ready);
      expect(store.checks, 3);
    },
  );

  test(
    'downloaded update recovers after restart and survives offline checks',
    () async {
      store.value = updateInfo(status: InstallStatus.downloaded);
      await engagement.check();
      expect(engagement.stage, UpdateStage.ready);
      store.failCheck = true;
      await engagement.check();
      expect(engagement.stage, UpdateStage.ready);
      store.failInstall = true;
      await engagement.installUpdate();
      expect(engagement.stage, UpdateStage.ready);
      expect(engagement.busy, false);
    },
  );

  test(
    'immediate update is never started without explicit permission',
    () async {
      store.value = updateInfo(flexible: false);
      await engagement.startUpdate(allowImmediate: false);
      expect(store.immediates, 0);
      expect(engagement.stage, UpdateStage.available);
      await engagement.startUpdate(allowImmediate: true);
      expect(store.immediates, 1);
      expect(store.downloads, 0);
    },
  );

  test('late check result does not notify disposed controller', () async {
    store.checkResult = Completer<AppUpdateInfo>();
    var changes = 0;
    engagement.addListener(() => changes++);
    final pending = engagement.check();
    engagement.dispose();
    final before = changes;
    store.checkResult!.complete(updateInfo());
    await pending;
    expect(changes, before);
    engagement = AppEngagement(prefs, store: store);
  });

  testWidgets('restored downloading update is polled until ready', (
    tester,
  ) async {
    store.value = updateInfo(status: InstallStatus.downloading);
    await engagement.check();
    expect(engagement.stage, UpdateStage.downloading);
    store.value = updateInfo(status: InstallStatus.downloaded);
    await tester.pump(const Duration(seconds: 21));
    expect(engagement.stage, UpdateStage.ready);
    expect(store.checks, 2);
  });
}
