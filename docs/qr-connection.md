# QR connection and backend flow — build 24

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
4. Nearby shows reachable peers and saved contacts. Normal private chats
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
| Private pairing | lib/services/pairings.dart, mesh_session_exchange.dart | One private QR scan and automatic reconnection using a separate credential for each pair |
| History | lib/services/local_phone.dart | App-private history-v1.json, temporary-file write followed by rename |
| Attachments | lib/services/media_vault.dart and platform media services | Separate local files and transport handling |
| Cloud | lib/services/path_registration.dart | Anonymous Firebase sign-in and a localPaths/UID document containing only path: history-v1.json |
| Cloud rules | firebase/firestore.rules | Owner-only anonymous get/delete and constrained create/update; no broad list permission |

Firebase is not the message transport. Its registration runs independently of
Bluetooth delivery and retries when offline. The rules above describe repository
source; this review did not verify the live deployment or run its emulator.

## Add a private chat

On both phones open Nearby → Connect via QR. One person shows their QR while
the other scans it. Selecting Add beside a nearby name restricts the invitation
and scanner to that contact ID. A saved contact connects automatically when
reachable. Each private conversation has a different member ID, session,
message queue and receipts. Use Back to switch chats without disconnecting.

## How pairing works

- The installation ID persists. Version 2 also carries a random, one-use
  invitation valid for two minutes while the QR page is open. A discovery hint
  can accelerate scanning. A name, ID or hint alone cannot start a private chat.
- The invitation is private. Anyone who obtains the live code may try to use
  it. Show it directly to the intended person. If copying the code, use a
  private channel and consider clipboard history. Never post it or send it
  to analytics. Closing the screen removes its unused invitation.
- The endpoints authenticate the X25519 offer and answer with HMAC-SHA256,
  binding both endpoint IDs, exchange ID and public keys. A separate HKDF
  output provides the reconnect credential after encrypted confirmation.
  Future sessions use fresh ephemeral keys and the saved pair credential.
  Credentials are stored in platform secure storage, scoped by installation
  and contact. A locked store prevents pairing until the phone is unlocked
  and the app reopened. This protocol has not had independent security review.
- Bluetooth discovery and relay consent remain separate. A relay needs no chat
  invitation to forward traffic. Blocking still takes priority. Group members
  must be connected and must accept the invitation.
- Update the relay and endpoints together. Older builds reject the new packet
  format. Legacy QR codes cannot add contacts. Existing chats need one fresh
  scan after upgrading from manual codes. Reinstalling creates a new identity.

See [phone tests](qr-phone-test.md) for concurrent chats, reconnect and relay.
