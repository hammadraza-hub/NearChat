# NearChat and Firebase Spark

Project [bluetooth-chat-6942d](https://console.firebase.google.com/project/bluetooth-chat-6942d/overview) uses the Spark plan. The Standard Firestore database is (default) in nam5. Anonymous authentication is enabled and Email/Password is disabled. No paid services or scheduled backups are required.

## What leaves the phone

The Android and Apple apps work offline from the first launch. The chat file lives in the app's private application support directory. The relative path is history-v1.json. The phone uses an atomic replacement when storing messages.

Once this file exists and connectivity permits, Firebase Authentication issues an anonymous ID in the background. The app writes the following document to localPaths/{uid} and remembers the server acknowledgement locally to avoid writing on every message.

```json
{"path":"history-v1.json"}
```

This relative path is the same on each installation. The anonymous UID identifies the record. The phone resolves its own application support directory. A different phone cannot use this value to recover chats. Clearing chat history empties the local file. An uninstall can leave an anonymous ID and a path record in Firebase.

Photos, recordings and audio files stay in the local attachments directory and are exchanged over Bluetooth. The app does not send messages, contacts, display names, avatars or absolute device paths to Firestore. Firebase maintains authentication and operational metadata. The browser preview stores sample data in browser preferences and never registers a path.

## Verification

Build 23 adds optional Firebase Analytics, off by default, separately from this
Firestore path record. Enabled analytics sends usage events and SDK device/app
metadata; it never sends message content or NearChat contact identities.
See [analytics.md](analytics.md) for consent, events and DebugView testing.
The live Analytics property/link status has not been verified.

The app uses lib/firebase_options.dart for its two mobile clients. No admin credentials are required. The deployed rules are mirrored in firebase/firestore.rules. They permit only the owning anonymous identity to access its document. They reject any field other than path and require the exact filename.

For local testing start the Firebase emulators, then run the check in a second terminal.

```sh
firebase emulators:start --only auth,firestore --project demo-nearchat
node firebase/check.mjs
```

The optional command `node firebase/check.mjs --live` creates two temporary anonymous identities and one test path on the Spark project, verifies access boundaries and cleans up those resources. It uses the Android app's public client configuration.

To verify on a phone, create a chat without internet, reopen it, then connect to the internet. Check for one path document in the console and confirm additional messages only change local history. No login prompt should appear.
