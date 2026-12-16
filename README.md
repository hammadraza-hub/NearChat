# NearChat 0.6.1

Flutter text, photo and audio chat for nearby phones. A brief, skippable splash appears during local startup. The seven main screens share the same Material theme on Android, iOS and the browser preview.

## Run

Use Flutter stable (developed on 3.50.3). The Android, iOS and web runners are already in the repo. From this folder, run:

```sh
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d DEVICE_ID
```

Android requires the Android SDK and Java. iOS requires a Mac, Xcode, signing and a supported deployment target. The current debug APK targets Android ARM64. The current Android and Apple client IDs are com.example.nearchat. If you change either ID for publication, register the new ID in Firebase and regenerate the mobile client options.

## If Android discovery finds no chats

Keep both screens awake and allow Nearby devices. On Android 11 and earlier, also enable Location for scanning. Start on only one phone. Wait for **Broadcasting chat**, then try **Find a chat** on the other phone. If the scan times out after 25 seconds, try swapping roles.

For a private chat between two Android phones, pair them in the phones’ Bluetooth settings first. Install 0.6.1 on both phones. On the first, open **Nearby → Paired phones → Start paired chat**. On the second, choose **Nearby → Paired phones → Choose paired phone** and tap **Join** beside the first phone. Accept on the first phone, then open the conversation. Both phones must use the same mode.

## Try it on two phones

1. Choose a display name and avatar on each phone. No account is needed.
2. Keep NearChat in the foreground. Enable Bluetooth. On the first phone select **Nearby → Start a chat**. For a group use **Create group** instead.
3. On the other phone choose **Nearby → Find a chat**, select a NearChat device and press **Join**. Grant the system permissions. Older Android phones may require Location.
4. The host approves the request on Nearby. Both participants can open the conversation. To add more group members, return to Nearby. Keep the host connected. A single group supports up to six guests, subject to the phones' Bluetooth capabilities.
5. Try a message, emoji and Urdu. Incoming items are saved locally. Outgoing messages show delivery ticks in both the chat and the conversation list.
6. Open chat details to disconnect or delete an inactive conversation. Settings controls nickname, avatar, appearance and local history.

The browser is an offline UI preview with sample contacts and browser storage. Only phones register their relative file path with [Firebase Spark](docs/FIREBASE.md). No login screen or manual sign-up is required.

## Send a photo or audio

Install 0.6 on all phones to enable read receipts. Open a connected chat and keep both phones nearby while sending.

- Tap the camera for a new photo, or tap **+ → Gallery**. Check the preview and tap **Send**. Tap a received photo to open it, then pinch to zoom. Photos are resized and converted to JPEG.
- Tap the microphone when the text box is empty. Allow microphone access and record for up to 30 seconds. Choose **Stop & review**, play the note and send it or cancel.
- Use **+ → Audio file** for a short MP3 or M4A clip. Attachments are capped at 192 KiB each. The size restriction keeps Bluetooth transfers manageable even on devices with small packets.
- A progress indicator shows the outgoing transfer. Keep the connection open until delivery is confirmed. If interrupted, reconnect and use **Retry**.
- Messages and attachments are stored locally. There is no Firebase media upload. The browser preview only saves to browser storage, which has a limited quota. Camera, picker and microphone availability depend on the device and its permission settings.

## Message ticks

- A clock indicates that Bluetooth is still sending. A single grey tick indicates that the write finished or the group host received the message.
- Two grey ticks indicate receipt by the other phone, or all intended group members.
- Two blue ticks indicate that the message was on screen in each recipient’s active chat. For audio this records visibility, not playback.
- An error icon and **Retry** are available if delivery could not be confirmed. Older devices that lack the read protocol cannot report a read.
- Browser sample chats simulate the three tick states. Actual phone receipts use Bluetooth only. A private read made offline is queued locally for the next direct connection to the same peer.

## Limits and checks

- BLE is foreground-only. Group sessions are hosted on one phone. Disconnection requires manual reconnection. No background delivery or mesh. Hosts can read group messages. There is no end-to-end encryption or verified identity. Use non-sensitive test messages.
- Chat text and media are stored on the phone in the app support directory. There is no cloud restore. Clearing app storage or uninstalling the app can permanently erase history.
- The protocol tests simulate three endpoints. Live Firestore path isolation was checked with two temporary anonymous identities. Real Android and iOS interoperability and Apple builds still need verification. See [Bluetooth](docs/BLUETOOTH.md).
- Source includes no Google account credentials. Do not put service-account keys in the app.
