# QR connection and backend flow — build 21

This review covers the source paths for startup, local storage, chat delivery,
Bluetooth discovery, reconnect, relay, presence and the Firebase integration.
Android hardware behavior and deployed Firebase settings require separate
device/deployment checks.

## App flow

1. Startup loads preferences, saves the installation identity and reads local
   history while the intro is shown. A storage failure prevents entry.
2. Terms acceptance is followed by the relay permission screen. Home remains
   unavailable until consent and required device permissions are granted.
3. Profile setup runs when no name is saved. Home starts the Bluetooth mesh.
4. Nearby shows reachable peers and verification requests. Normal private chats
   use a direct route or available relay route without a separate mesh chat mode.
5. Text can be composed while disconnected in an existing private conversation.
   It is saved as queued and retried when a verified route becomes available.
6. Delivery/read receipts update message status. Online/last-seen represents what
   this phone has observed, rather than a global server presence service.

## Backend responsibilities

| Area | Source | Behavior |
| --- | --- | --- |
| State and messages | lib/state/app_state.dart, mesh_chats.dart, receipts.dart | Conversations, queues, approvals, status and retry coordination |
| BLE transport | lib/services/chat_transport.dart, android_nearby.dart; Android Nearby.kt and vendored BLE plugin | Advertising, discovery, framing, GATT links and lifecycle |
| Routes | lib/services/live_mesh.dart, bluetooth_mesh_router.dart, mesh_relay.dart | Neighbor discovery, live routes, bounded forwarding and reconnect |
| Session verification | Existing mesh handshake/session services | Both endpoints verify before private messaging; QR uses this existing flow |
| History | lib/services/local_phone.dart | App-private history-v1.json, temporary-file write followed by rename |
| Attachments | lib/services/media_vault.dart and platform media services | Separate local files and transport handling |
| Cloud | lib/services/path_registration.dart | Anonymous Firebase sign-in and a localPaths/UID document containing only path: history-v1.json |
| Cloud rules | firebase/firestore.rules | Owner-only anonymous get/delete and constrained create/update; no broad list permission |

Firebase is not the message transport. Its registration runs independently of
Bluetooth delivery and retries when offline. The rules above describe repository
source; this review did not verify the live deployment or run its emulator.

## New QR flow

Nearby or Settings -> Connect via QR -> My QR / Scan QR / Paste contact code.

Each installation has its own saved full identity. The contact QR contains that
identity, the display name, a format version and, on active Android BLE sessions,
an optional rotating discovery hint. Identical names do not select the same user.
Clearing application data or reinstalling creates a new identity.

The scanner accepts only the versioned NearChat contact format. A scan:

1. Rejects self, blocked contacts and unavailable/unauthorized connection modes.
2. Starts mesh discovery when needed without interrupting another legacy session.
3. Prioritizes a matching advertisement hint when the outgoing link is free.
4. Finds the full target identity on a direct or relay route.
5. Starts the existing verification exchange and shows its progress.
6. Offers Open chat after both endpoints have verified.

The hint is a scheduling aid, not approval or authentication. Missing/stale hints
fall back to normal discovery. A saved old QR still locates the same installation.
The QR picture can change as the name or radio hint changes; its user ID stays
the same. Current Android hints can reduce choosing unrelated candidates, but
QR does not extend radio range or guarantee a fixed connection time.

Safety verification also supports QR. One phone shows its safety QR, the other
scans it, then shows a reciprocal QR so the first phone can scan back. Manual code
entry remains available. The contact QR and safety QR are separate formats.
Camera denial leaves copy/paste and manual verification available.

## Connect and reconnect review

- Legacy/direct reconnect remembers its approved target, retries with backoff and
  checks alternate discoveries when a BLE address changes.
- Normal relay chats reconnect while relay permission is allowed. Their behavior
  is separate from the Settings switch now labeled Reconnect saved direct chat.
- A temporarily lost mesh route can resume an existing verified in-memory
  session. A full app/radio-session restart may require verification again.
- Relay startup failures schedule another attempt. Manual stop, permission
  withdrawal and terminal errors release the foreground background service;
  active automatic retry paths retain it.
- Existing links are not dropped just to chase a scanned QR. With the outgoing
  slot occupied and no route to the target, the QR attempt may time out.

## Issues corrected in this change

1. Identity persistence failures were ignored. Startup now checks the write
   result before allowing an identity to be presented as saved.
2. Stop-with-reason paths could leave the Android foreground service running.
   Terminal stops now release it, with explicit retention for reconnect retries.
3. The old Auto-connect label did not explain the difference between legacy and
   relay reconnect. Settings now states the scope.
4. The new safety QR dialog needed fixed-size QR layout and reciprocal display.
   Both are covered by a small-screen widget test.

## Current limitations and follow-up work

- Intermediate relays forward over live connections; they do not persist transit
  messages for later delivery. Offline private text stays at the sender.
- Offline text queue behavior does not imply equivalent offline delivery for all
  media or group operations.
- Mesh session trust is not persisted across every restart. Durable remembered
  verification would be a separate identity/session-lifecycle feature.
- Current topology has one outgoing BLE connection, bounded incoming neighbors/
  routing tables and a six-hop forwarding limit. It is not unlimited phone use.
- Bluetooth must be enabled, NearChat must be installed/running and relay consent
  must be granted on participating phones.
- Screen-off operation depends on device power policy. Force-stop/task removal
  and some vendor battery policies can end service operation.
- Android scanning, advertising hints, physical range and reconnect latency need
  real-phone measurements. iOS camera text is updated but no iOS build was run.

## Verification

Automated coverage includes full-ID QR parsing, invalid formats, persistence
failure, self/blocked contacts, timeouts, hint prioritization with duplicate
names, stale hints over a three-node relay, two-sided verification, queued text
after disconnect/reconnect, background cleanup and small-screen QR dialogs.
Final validation: flutter analyze --no-pub reported no issues; flutter test
--no-pub --reporter expanded passed all 121 tests. The debug Android APK built
successfully and passed apksigner verification. No physical Android device was
connected, so camera/radio hardware testing remains outstanding.

Build tooling also reports a future Flutter compatibility warning for the
vendored BLE plugin's Kotlin Gradle Plugin usage. It does not fail this build;
plugin migration should be handled before upgrading to a Flutter version that
removes that compatibility.

QR rendering uses qr_flutter 4.1.0 and scanning uses mobile_scanner 7.5.1.
The Android scanner retains the default bundled model for offline scanning.

- https://pub.dev/packages/qr_flutter/versions/4.1.0
- https://pub.dev/packages/mobile_scanner/versions/7.5.1
