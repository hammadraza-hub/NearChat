# Build 21: two-phone QR and three-phone relay test

Install the same build 21 test APK on phones A, B and C. Keep the existing app
data when updating from the previous compatible test APK. Complete Terms,
relay consent and profile setup on each phone. Allow Bluetooth/Nearby devices;
allow Camera on phones that scan. Start with all apps in the foreground.

## QR connection: A and C

1. On C, open Nearby -> Connect via QR and leave My QR visible.
2. On A, open Connect via QR -> Scan QR and scan C.
3. A should find C and offer Verify safety code. On C, return to Nearby and open
   the pending verification for A.
4. On C choose Show my safety QR; on A choose Scan safety QR.
5. A now displays a reciprocal safety QR. C scans it. Finish both dialogs.
6. A chooses Open chat. Send text both ways and check delivery/read status.
7. Give B and C the same display name, then repeat with C's QR: A must select C.

Contact QR is stable in identity across normal launches. To check fallback,
save/copy C's contact code, restart C's Bluetooth session, then use the old code
on A. It should still find C, though it may take normal discovery time.

## Disconnect and reconnect

1. Keep A and C verified. Move C out of range while keeping NearChat running.
2. Type and send a numbered message from A. The composer must remain available
   and the message must remain queued.
3. Return C to range. Wait for route recovery, then check the message arrives
   once and A's status changes after a receipt.
4. Repeat with Bluetooth off/on on C. A full radio-session restart can require
   safety verification again; this is different from a temporary lost link.
5. Repeat screen-off for several minutes and record device model, Android
   version, battery policy and reconnect time.

## Three-phone relay: A -> B -> C

1. First verify A and C while nearby. B needs only its one-time relay consent
   and a running NearChat Bluetooth session.
2. Move A and C beyond direct range with B between them, within reach of both.
3. Check Bluetooth diagnostics and send a numbered message from A to C, then C
   to A. B should not receive a private conversation with that message.
4. Turn B's Bluetooth off while A and C remain beyond direct range. A's next
   private text should queue.
5. Restore B's Bluetooth and NearChat session; check route recovery and delivery.

If A and C can still communicate with B turned off, a direct route may still
exist; that run does not demonstrate relay. Walls and phone placement affect
range, so record the diagnostics and repeat at several positions.

## Negative and fallback checks

- Scan your own QR: helpful error, no connection.
- Scan a blocked user's QR: no connection until explicitly unblocked.
- Scan a website QR: rejected as a non-NearChat contact code.
- Deny Camera: scanner shows help; Paste contact code still works.
- Leave a target offline: bounded timeout and retry, unrelated chats stay active.
- Verify that quitting the scanner releases the camera.

Record for each run: device models, Android versions, placement/distance,
Bluetooth diagnostic route/PHY, time from scan to contact found, time to delivery
after reconnection, and whether duplicate messages appeared. Automated tests do
not replace these hardware checks.
