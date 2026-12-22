import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nearchat/services/usage_analytics.dart';
import 'package:nearchat/services/qr_connection.dart';
import 'package:nearchat/services/contact_qr.dart';
import 'package:nearchat/state/app_state.dart';
import 'package:nearchat/firebase_options.dart';
import 'bluetooth_mesh_router_test.dart' show FakeRadio;
import 'reconnect_test.dart' show MemoryPreferences;

class FakeAnalyticsSink extends AnalyticsSink {
  final settings = <bool>[];
  final events = <UsageEvent>[];
  bool available = true, failConfigure = false, failEvent = false;
  Completer<void>? eventGate;
  @override
  bool get supported => available;
  @override
  Future<void> configure(bool enabled) async {
    settings.add(enabled);
    if (failConfigure) throw StateError('SDK unavailable');
  }

  @override
  Future<void> event(UsageEvent value) async {
    if (eventGate != null) await eventGate!.future;
    if (failEvent) throw StateError('Offline SDK');
    events.add(value);
  }
}

class FailedAnalyticsPreferences extends MemoryPreferences {
  @override
  Future<bool> setBool(String key, bool value) async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late FakeAnalyticsSink sink;
  late UsageAnalytics analytics;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sink = FakeAnalyticsSink();
    analytics = UsageAnalytics(prefs, sink: sink);
  });
  tearDown(() => analytics.dispose());

  test(
    'collection defaults off and does not record actions before opt-in',
    () async {
      analytics.event(UsageEvent.qrStarted);
      await analytics.initialize();
      analytics.event(UsageEvent.chatOpened);
      await Future<void>.delayed(Duration.zero);
      expect(analytics.enabled, false);
      expect(sink.settings, [false]);
      expect(sink.events, isEmpty);
    },
  );

  test(
    'saved consent restores and startup event is logged only once',
    () async {
      await prefs.setBool(UsageAnalytics.preferenceKey, true);
      analytics.dispose();
      analytics = UsageAnalytics(prefs, sink: sink);
      await analytics.initialize();
      await analytics.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(sink.settings, [true]);
      expect(sink.events, [UsageEvent.appStarted]);
    },
  );

  test('typed events have valid unique bounded Firebase names', () async {
    expect(await analytics.setEnabled(true), true);
    for (final event in UsageEvent.values) {
      expect(event.eventName, matches(RegExp(r'^[a-z][a-z0-9_]{0,39}$')));
      analytics.event(event);
    }
    await Future<void>.delayed(Duration.zero);
    expect(sink.events, UsageEvent.values);
    expect(
      UsageEvent.values.map((e) => e.eventName).toSet().length,
      UsageEvent.values.length,
    );
  });

  test(
    'withdrawal discards queued actions and persists the disabled choice',
    () async {
      await analytics.setEnabled(true);
      sink.eventGate = Completer<void>();
      analytics.event(UsageEvent.qrStarted);
      analytics.event(UsageEvent.qrConnected);
      await Future<void>.delayed(Duration.zero);
      final disabled = analytics.setEnabled(false);
      sink.eventGate!.complete();
      expect(await disabled, true);
      analytics.event(UsageEvent.chatOpened);
      await Future<void>.delayed(Duration.zero);
      expect(sink.events, [UsageEvent.qrStarted]);
      expect(sink.settings.last, false);
      expect(prefs.getBool(UsageAnalytics.preferenceKey), false);
    },
  );

  test(
    'SDK initialization and event failures do not escape to chat callers',
    () async {
      sink.failConfigure = true;
      await analytics.initialize();
      expect(await analytics.setEnabled(true), false);
      expect(analytics.enabled, false);
      expect(prefs.getBool(UsageAnalytics.preferenceKey), false);
      sink.failConfigure = false;
      expect(await analytics.setEnabled(true), true);
      sink.failEvent = true;
      analytics.event(UsageEvent.chatOpened);
      await Future<void>.delayed(Duration.zero);
      sink.failEvent = false;
      analytics.event(UsageEvent.qrStarted);
      await Future<void>.delayed(Duration.zero);
      expect(sink.events, [UsageEvent.qrStarted]);
    },
  );

  test('withdrawal survives a failed SDK call and the next launch', () async {
    expect(await analytics.setEnabled(true), isTrue);
    sink.failConfigure = true;
    expect(await analytics.setEnabled(false), isFalse);
    expect(analytics.enabled, isFalse);
    expect(prefs.getBool(UsageAnalytics.preferenceKey), isFalse);
    analytics.dispose();
    sink.failConfigure = false;
    analytics = UsageAnalytics(prefs, sink: sink);
    await analytics.initialize();
    await Future<void>.delayed(Duration.zero);
    expect(sink.settings.last, isFalse);
    expect(sink.events, isEmpty);
  });

  test('failed consent persistence cannot enable SDK collection', () async {
    analytics.dispose();
    analytics = UsageAnalytics(FailedAnalyticsPreferences(), sink: sink);
    expect(await analytics.setEnabled(true), false);
    expect(sink.settings, isNot(contains(true)));
    expect(analytics.enabled, false);
  });

  test('unsupported platforms and disposed queues remain silent', () async {
    sink.available = false;
    await analytics.initialize();
    expect(await analytics.setEnabled(true), false);
    expect(sink.settings, isEmpty);
    sink.available = true;
    await analytics.setEnabled(true);
    analytics.event(UsageEvent.chatOpened);
    analytics.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(sink.events, isEmpty);
    analytics = UsageAnalytics(prefs, sink: sink);
  });

  test(
    'QR failure emits only fixed events, never contact fields or error text',
    () async {
      await analytics.setEnabled(true);
      final app = AppState(prefs, analytics: analytics, transport: FakeRadio());
      final qr = QrConnection(
        app,
        ContactQr(id: app.identity, name: 'Private profile'),
      );
      await qr.start();
      await Future<void>.delayed(Duration.zero);
      expect(sink.events, [UsageEvent.qrStarted, UsageEvent.qrFailed]);
      qr.dispose();
      app.dispose();
      analytics = UsageAnalytics(prefs, sink: sink);
    },
  );

  test(
    'native Android registration matches Dart and starts collection disabled',
    () {
      final xml = File(
        'android/app/src/main/res/values/firebase.xml',
      ).readAsStringSync();
      expect(xml, contains(DefaultFirebaseOptions.android.appId));
      expect(xml, contains(DefaultFirebaseOptions.android.projectId));
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(
        manifest,
        contains(
          'android:name="firebase_analytics_collection_enabled" android:value="false"',
        ),
      );
      expect(
        manifest,
        contains(
          'android:name="com.google.android.gms.permission.AD_ID" tools:node="remove"',
        ),
      );
      final plist = File(
        'ios/Runner/Info.plist',
      ).readAsStringSync().replaceAll('\r\n', '\n');
      expect(
        plist,
        contains(
          '<key>FIREBASE_ANALYTICS_COLLECTION_ENABLED</key>\n    <false/>',
        ),
      );
    },
  );
}
