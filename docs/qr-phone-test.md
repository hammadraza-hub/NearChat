# Build 25 — private chat, reconnect and relay tests

Install the same build 25 test APK on phones A, B and C. Keep the existing app
data when updating from the previous compatible test APK. Complete Terms,
relay consent and profile setup on each phone. Allow Bluetooth/Nearby devices;
allow Camera on phones that scan. Start with all apps in the foreground.

## QR connection: A and C

1. On C, open Nearby -> Connect via QR and leave My QR visible.
2. On A, open Connect via QR -> Scan QR and scan C.
3. A taps Open chat. C can open the new conversation on the QR page or in Chats.
4. Send text both ways and check that B sees no private conversation.
5. Repeat with B. A should now have two independent chats. Alternate between
   them using Back and Chats. Send replies from B and C while A has the other
   conversation open. Check the author, destination, unread count and receipts.
6. Try an expired, previously used or closed invitation from a fourth unpaired
   device. No chat should be created. A saved contact should reconnect even
   when the original QR is gone.
7. Give B and C the same display name and check that the selected QR determines
   the destination. Deny camera access and use a fresh, privately pasted code.

## Disconnect and reconnect

With A and C paired, open C's chat on A. Use Chat details → Disconnect on A
only. Leave C running. Send one numbered text while offline and type a draft.
Tap the red Disconnected / Connect button at the top of the conversation.
Check that the same chat returns to Online, the draft stays intact, and C
receives the queued text only once. No QR or Nearby screen should appear.
Repeat with C out of reach. After 30 seconds the button should allow a retry.
Bring C back into range and check that automatic reconnect still works.

1. Keep A and C connected. Move C out of range while keeping NearChat running.
2. Type and send a numbered message from A. The composer must remain available
   and the message must remain queued.
3. Return C to range. Wait for route recovery, then check the message arrives
   once and A's status changes after a receipt.
4. Repeat with Bluetooth off/on on C. Restart C and then both endpoints.
   No additional scan should be needed for a saved pair.
5. Repeat screen-off for several minutes and record device model, Android
   version, battery policy and reconnect time.

## Three-phone relay: A -> B -> C

1. First pair A and C while nearby. B needs only its one-time relay consent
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
