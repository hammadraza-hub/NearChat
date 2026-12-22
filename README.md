# Bluetooth Chat 1.0.0

Flutter text, photo and audio chat for nearby phones. A brief, skippable splash appears during local startup. The seven main screens share the same Material theme on Android, iOS and the browser preview.

## Nearby chat

After accepting the terms, allow Bluetooth relaying on each phone. Keep the app open and Bluetooth on. Nearby links form automatically. For example, A and C can chat through B when both are in range of B. Open **Nearby → Connect via QR** on both endpoints. A scans C’s private QR once, then taps **Open chat**. B does not need the invitation. Repeat with another person to keep multiple private chats connected. Return to **Chats** to switch conversations. Use the same updated version on every participating phone, including relays.

For a group, connect each pair first. Select **New group**, invite two to six people and accept on the other phones. Open the group once everyone is connected. History stays on each endpoint. Private text waits on the sender when the route goes offline. See [the phone test procedure](docs/BLUETOOTH.md) for interruption and retry checks.

## Run

Use Flutter stable (developed on 3.50.3). The Android, iOS and web runners are already in the repo. From this folder, run:

```sh
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d DEVICE_ID
```

Android requires the Android SDK and Java. iOS requires a Mac, Xcode, signing and a supported deployment target. The current debug APK targets Android ARM64. The Android application ID and iOS bundle ID are `com.bluetoothchat.offline`, registered in the existing Firebase project. Firebase options in `lib/firebase_options.dart` match the downloaded Android and iOS configurations; verify Firebase connectivity on devices before release.

## If Android discovery finds no chats

Keep Bluetooth on, the app open and Nearby devices permission enabled on each phone. On Android 11 and earlier, also enable Location for scanning. For a first check, put two phones next to one another and look in **Nearby**. For a routed check, keep a third relay phone within range of each endpoint.

The moving radar shows an active scan. Green dots appear as chats are discovered. The positions are illustrative and do not indicate direction or distance. With reduced motion enabled, the radar stays still and the count updates as usual.

For a private chat between two Android phones, pair them in the phones’ Bluetooth settings first. Install the same app version on both phones. On the first, open **Nearby → Paired phones → Start paired chat**. On the second, choose **Nearby → Paired phones → Choose paired phone** and tap **Join** beside the first phone. Accept on the first phone, then open the conversation. Both phones must use the same mode.

## Try it on two phones

1. Accept the terms, allow relaying and grant Bluetooth access on each phone.
2. Choose a display name and avatar. Open **Nearby** on both phones.
3. On one phone tap **Add** next to your contact. Have them scan your QR under **Connect via QR**. Keep this invitation private. It expires in two minutes or when the QR page closes.
4. Tap **Chat**. The same conversation uses either a direct link or a route through participating phones.
5. Try a message, emoji and Urdu. Incoming items are saved locally. Outgoing messages show delivery ticks in both the chat and the conversation list.
6. Open chat details to disconnect or delete an inactive conversation. Settings controls nickname, avatar, appearance and local history.

The browser is an offline UI preview with sample contacts and browser storage. Only phones register their relative file path with [Firebase Spark](docs/FIREBASE.md). No login screen or manual sign-up is required.

## Send a photo or audio

Open a connected chat. Keep all participating phones, including any relay phones, connected while sending.

- Tap the camera for a new photo, or tap **+ → Gallery**. Check the preview and tap **Send**. Tap a received photo to open it, then pinch to zoom. Bluetooth Chat makes a JPEG copy with a maximum long edge of 720 pixels and a 20 KiB size limit. The preview shows the actual copy and size that will be sent. The original stays on the phone.
- Tap the microphone when the text box is empty. Allow microphone access and record for up to 30 seconds. Choose **Stop & review**, play the note and send it or cancel. New voice notes request mono AAC at 16 kHz and 16 kb/s. Actual file size depends on the recorder.
- Use **+ → Audio file** for a short MP3 or M4A clip. Attachments are capped at 192 KiB each. Imported MP3 and M4A clips keep their existing encoding. Update both phones for compact binary transfers.
- A progress indicator shows the outgoing transfer. Keep the connection open until delivery is confirmed. If interrupted, reconnect and use **Retry**.
- Messages and attachments are stored locally. There is no Firebase media upload. The browser preview only saves to browser storage, which has a limited quota. Camera, picker and microphone availability depend on the device and its permission settings.

## Message ticks

- A clock indicates that Bluetooth is still sending. A single grey tick indicates that the write finished or the group host received the message.
- Two grey ticks indicate receipt by the other phone, or all intended group members.
- Two blue ticks indicate that the message was on screen in each recipient’s active chat. For audio this records visibility, not playback.
- An error icon and **Retry** are available if delivery could not be confirmed. Older devices that lack the read protocol cannot report a read.
- Browser sample chats simulate the three tick states. Actual phone receipts use Bluetooth only. A private read made offline is queued locally for the next direct connection to the same peer.

## Limits and checks

- Keep BLE in the foreground. Direct and paired chats do not use end-to-end encryption. Direct group hosts can read group messages. Nearby chat uses per-recipient encryption and automatic authentication after the first private QR scan. Its protocol has not been independently audited. Relay phones share discovery metadata and relay only over live links.
- Chat text and media are stored on the phone in the app support directory. There is no cloud restore. Clearing app storage or uninstalling the app can permanently erase history.
- The protocol tests simulate three endpoints. Live Firestore path isolation was checked with two temporary anonymous identities. Real Android and iOS interoperability and Apple builds still need verification. See [Bluetooth](docs/BLUETOOTH.md).
- Source includes no Google account credentials. Do not put service-account keys in the app.
