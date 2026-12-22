# Reviews and Google Play updates — build 22

## Review card

The app records one launch in main's startup loader after local data has loaded.
Rebuilding the UI, changing theme, navigating between screens, and returning
from the background do not increment this count. A second fresh process launch
makes the review card eligible. Existing installations begin this count after
upgrading to this feature.

The card appears on Home after Terms, relay permission and profile setup. It
offers Write review and Not now, and does not block access to chat. Dismissal is
saved: the card does not automatically reappear. Settings retains Write a review.
If local preferences cannot be written, review prompting is skipped without
blocking startup.

Write review opens this application's Google Play listing using in_app_review.
The app does not collect star ratings itself, filter users by sentiment, claim
a review was submitted, or upload review data to Firebase. This explicit store
action avoids relying on the quota-limited native requestReview popup, whose
display cannot be guaranteed on a particular launch. The custom card itself can
be tested in the debug APK; completing a public review needs a published listing.

## Update behavior

Android uses in_app_update and Google's Play update API for the installed
package com.bluetoothchat.offline.

- Home checks in the background after onboarding; network/store errors do not
  block Bluetooth chat.
- An available update appears as an in-app banner. Settings also contains
  Check for updates with its current status or a useful error message.
- A flexible update downloads after the user chooses Update and approves the
  Play flow. Chat remains usable while downloading.
- A completed download shows Restart to install. The app asks for confirmation
  before installation, since a restart interrupts Bluetooth connections.
- If Play only allows an immediate update, a separate confirmation precedes
  that update flow. Canceling leaves the application usable.
- App resume checks are throttled. Previously downloaded updates are recovered
  from Play's state; restored active downloads are polled for completion.
- Duplicate checks/download starts are prevented. Store-check timeouts and
  polling timers are canceled when the app controller is disposed.
- Nothing downloads or installs an APK from GitHub or an arbitrary URL.

No remote app version is hard-coded in Firebase. Google Play determines update
availability for each user's release track, account, installed version and
rollout eligibility.

## Play Console setup and end-to-end testing

The code integration is ready for Google Play distribution. It does not create
a listing, upload an app bundle or publish a release.

1. Use the existing Play Console application for com.bluetoothchat.offline.
   Ensure the release signing/upload configuration belongs to that application.
2. Build a release app bundle with the project's configured release signing:
   flutter build appbundle --release.
3. Upload it to an internal test track or internal app sharing. Install the
   base build through Google Play with a test account eligible for that track.
4. Upload a subsequent build with a higher version code (for example 23 after
   22). Keep the application ID/signing identity compatible.
5. Follow Google's internal-app-sharing instructions if using that channel:
   visit the higher-version link without installing the newer build, then open
   the installed older app.
6. Test update detection, cancel, retry, flexible download, returning from the
   background, and explicit installation. Confirm chats still load after update.

The standalone debug APK is suitable for checking the review card and Settings
UI. Google Play update delivery requires an eligible Play distribution; an
offline or ineligible installation should show a handled error, not a fake
successful update. This task does not verify Play Console access or deployment.

For the review card: launch a clean installation once, complete onboarding,
close its process, then launch again. Choose Not now, relaunch, and check that the
card stays dismissed. Settings -> Write a review remains available. Do not clear
an existing user's app data just to test this, as that removes local chats.

## Platforms and validation

Play updates are Android-only. iOS review listing support is enabled only when a
real App Store ID is supplied through --dart-define=APP_STORE_ID=...; no ID is
invented. Web/desktop preview does not request these platform features.

Tests cover second-launch persistence, dismissal, foreground resumption,
duplicate actions, offline errors, cancellation, download recovery, immediate
update consent, explicit restart, and disposal during pending store operations.
Physical Play Store end-to-end testing remains necessary.

Final local validation: static analysis reported no issues; all 133 tests passed.
The Android debug APK built successfully and passed apksigner verification.
No physical device was connected. The build reports a future Flutter/Kotlin
migration warning for bluetooth_low_energy_android and in_app_review; it does
not prevent this build but should be addressed before a future SDK upgrade.

Dependencies: in_app_review 2.0.12 and in_app_update 5.0.0.

References:

- https://developer.android.com/guide/playcore/in-app-updates/test
- https://developer.android.com/guide/playcore/in-app-review
- https://pub.dev/packages/in_app_review/versions/2.0.12
- https://pub.dev/packages/in_app_update/versions/5.0.0
