# Bluetooth range upgrade (build 20)

Android BLE chat, reconnect and normal-chat relay share these changes:

- Optional local override of bluetooth_low_energy_android 6.2.1 (license retained).
  Supported controllers initiate on 1M/Coded and request Coded S8 on incoming
  and outgoing GATT links. A peer may keep 1M; requests are not guarantees.
- Legacy connectable advertising remains available at high requested power.
  An optional second Coded connectable advertising set is started when supported.
  Failure of the optional set leaves legacy advertising available.
- Native scans include extended advertisements and all supported PHYs, with
  legacy fallback for unsupported features. Mesh uses a service filter so
  screen-off scanning is eligible to continue. The duty cycle becomes balanced
  after 45 seconds when NearChat has a GATT link, returning to fast scanning
  when no NearChat link remains. Scans are not restarted on each sighting.
- Successful discovery is deduplicated; signal samples refresh every five
  seconds and expire after 30 seconds. Failed registration can retry on the
  next sighting. RSSI is a link-quality hint, never a meter estimate.
- Direct reconnect retries use 2/4/8/16/32 seconds. Relay candidates retry at
  2/4/8/16/30 seconds plus jitter, with immediate scheduling after link loss.
  Relay approval timeout is 20 seconds.
- Routes use bounded advertised cost plus local signal, heartbeat age and
  write latency. Small improvements retain a healthy existing route; large
  improvements or link loss can switch immediately. Loop and hop checks,
  endpoint verification and delivery receipts remain in place. Old peers
  without cost metadata are interpreted using hop count.
- A connected-device foreground service and notification support background
  operation of the existing Flutter session. A renewable, time-bounded partial
  wake lock keeps that session processing. This consumes battery. Explicit
  disconnect, permission withdrawal, engine destruction and task removal stop
  the service. The service is not sticky and does not resurrect killed sessions.
- Settings > Bluetooth range status shows local hardware support, advertising,
  scan mode, background service, actual per-link TX/RX PHY, and chat routes.
  Capabilities and a requested PHY are never presented as a measured range.

## Compatibility and limits

Android 7+ remains supported; Coded/extended APIs require Android 8+ and compatible
hardware at both ends. Android power policies and controller behavior still
require real-device tests. Bluetooth Classic paired chat does not gain Coded
PHY. iOS retains its upstream transport behavior.

Relay requires NearChat and owner consent on every intermediate phone. A
continuous usable path is required for live delivery; offline text is queued
at the sender. This does not add persistent intermediate store-and-forward.
One outgoing GATT connection plus incoming links remains the topology limit.
A full process restart may require endpoint safety-code verification again.
No guaranteed distance or battery-life improvement is claimed.

## Validation

Run Flutter analysis and the targeted tests:
android_nearby_range_test, range_status_screen_test, range_policy_test,
reconnect_test, live_mesh_chat_test, bluetooth_mesh_transport_test,
offline_test, receipts_test and responsive_test.

Build a universal debug APK with build number 20. Compare the signing certificate
with the previous test APK before installing an update. Physical three-phone
range, background and battery tests are still required.
