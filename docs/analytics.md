# Firebase Analytics — build 23

NearChat includes firebase_analytics 13.2.0 for the existing project
[bluetooth-chat-6942d](https://console.firebase.google.com/project/bluetooth-chat-6942d/overview).
Analytics is separate from anonymous-auth/localPaths Firestore registration.
It is not a chat backend or cloud message backup.

## Enable and view

Usage analytics is off by default. An optional switch appears on the relay
permission screen and in Settings. It is independent of required relay consent.
Users can continue chatting without enabling analytics.

The SDK is disabled in AndroidManifest.xml and Info.plist before Dart startup.
Saved opt-in enables it on later launches. Advertising collection/consent and
automatic screen reporting are disabled. Android advertising-ID and ad-services
permissions are removed. Public native Firebase resources match
firebase_options.dart; they are client identifiers, not admin credentials.
Analytics and path registration share Firebase initialization.

The Firebase project must have Google Analytics enabled/linked to a property.
No live Console settings or event arrival were verified in this task. Check the
project's Analytics dashboard/integration if it asks to enable Analytics.

For Android development testing:

1. Install build 23, connect the phone to the internet and enable Usage analytics
   in NearChat Settings.
2. Enable debug reporting:

   adb shell setprop debug.firebase.analytics.app com.bluetoothchat.offline

3. Restart the app. Open Firebase Console -> Analytics -> DebugView.
4. Navigate to Nearby/Settings, scan a contact QR and establish a connection.
   Check for the events below. Normal reporting is batched; use DebugView for
   immediate validation.
5. Turn Usage analytics off. New custom actions should stop being reported.
   Previously uploaded data is not deleted by this local switch.
6. End debug reporting:

   adb shell setprop debug.firebase.analytics.app .none.

See [Firebase DebugView documentation](https://firebase.google.com/docs/analytics/debugview)
for debug traffic and reporting behavior.

## Custom events

All custom events have fixed names and no custom parameters. The SDK may attach
its own standard app/device/session metadata.

| Area | Events | Meaning |
| --- | --- | --- |
| Usage | nc_app_started, nc_home_viewed, nc_nearby_viewed, nc_settings_viewed, nc_chat_opened | Startup and selected main UI actions |
| QR | nc_qr_started, nc_qr_connected, nc_qr_failed | Connection attempt and outcome, without scanned data |
| Relay consent | nc_relay_enabled, nc_relay_disabled | User changed relay consent |
| Mesh | nc_mesh_started, nc_mesh_start_failed | Mesh radio startup outcome |
| Peer routes | nc_peer_connected, nc_relay_peer_connected, nc_peer_disconnected | Verified direct/indirect route and peer loss; route measured at verification |
| Legacy Bluetooth | nc_bluetooth_started, nc_bluetooth_start_failed | Radio startup outcome, not proof of message delivery |
| Legacy reconnect | nc_reconnect_attempt, nc_reconnect_connected | Automatic direct/paired reconnect attempt and completion |
| Review | nc_review_prompt_shown, nc_review_opened | Prompt displayed/store listing opened; not review submission |
| Updates | nc_update_available, nc_update_download_started, nc_update_downloaded, nc_update_install_requested, nc_update_failed | Play update states; requested installation is not confirmed installation |

These are flow counts, not a complete delivery ledger. An update becoming
available/ready again can produce another state event. Events before opt-in,
during initialization failure or after opt-out are dropped. The application
queue is bounded to 32 outstanding custom events. SDK failures do not interrupt
chat, QR or reconnect.

## Data boundaries

The instrumentation API accepts only a UsageEvent enum. It cannot accept a
message body, username, contact list, peer/user ID, Bluetooth address, room ID,
QR payload, safety code, media filename or arbitrary exception text. It does
not set user IDs or custom user properties. No message payload is logged.

Firebase Analytics still uses its own installation/session identifiers and
device/app metadata when enabled; this is not a claim of fully anonymous data.
Turning it off disables collection, resets local Analytics data and drops
queued custom events. It does not erase uploaded reports or delete the separate
Firestore path registration.

In-app Terms and the switch describe optional collection. The externally linked
privacy-policy page could not be retrieved during this task and was not edited.
Its published disclosure and store data declarations need to reflect optional
Firebase Analytics before distribution.

## Validation

Static analysis is clean and all 143 tests passed. Coverage includes default-off,
saved opt-in, withdrawal during queued actions, storage/SDK failures, platform
gating, disposal, fixed QR events, Settings and native configuration matching.
Android builds are checked locally. Physical phone DebugView arrival, the live
Analytics property and iOS builds require separate validation.

References: [Collection controls](https://firebase.google.com/docs/analytics/android/configure-data-collection)
and [Flutter setup](https://firebase.google.com/docs/analytics/flutter/get-started).
