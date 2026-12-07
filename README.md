# Family Screen Guard

A Flutter app for parents to monitor and manage their child's screen time.

## Features

- **Parent Dashboard** (web + Android): Add child devices, view usage, set blocked domains and bedtime
- **Child App** (Android): Managed device that respects parent settings
- **Real-time sync** via Firebase Firestore
- **Pairing code** system to link child device to parent account

## Architecture

```
Flutter app
├── Web (Firebase Hosting)   ← Parent dashboard
└── Android APK              ← Child device

Firebase
├── Authentication           ← Parent login
├── Firestore                ← Device rules, usage stats, requests
└── Hosting                  ← Web dashboard
```

## Setup

### Parent (Web)
1. Go to the hosted URL
2. Sign up / Sign in
3. Add Device → enter device name → a pairing QR code appears (reopen it later with the key icon on the device card)

### Child Device (Android)
1. Download APK from [GitHub Releases](https://github.com/EunnaPark/family-screen-guard/releases)
2. Install APK (enable "Install from unknown sources" in settings)
3. Tap **Register as Child Device** → **Scan QR Code** and point the camera at the parent's screen
   (or paste the text code shown under the QR)

### Uninstall Protection (optional, Android device-owner mode)

Without this, the child can uninstall the app or switch its VPN off in Settings.
With it, the app becomes the phone's *device owner* and:

- the app can't be uninstalled, force-stopped or have its data cleared
- the DNS filter runs as an **always-on VPN** (starts at boot, can't be turned off in Settings)
- factory reset from Settings, safe mode, adding users and changing the clock are blocked

The parent controls it with the **Uninstall Protection** switch on the device's Block tab.
Turning it off (or deleting the device) makes the app give up device owner so it can be
uninstalled. **Turning it back on afterwards needs this setup again.**

One-time setup (needs a computer and a USB cable):

1. Install and pair the app on the child phone as above.
2. On the phone: **Settings → Accounts** — remove *every* account (Google, Samsung, …).
   Android refuses device-owner setup while any account exists. They can be added back in step 6.
   Also remove any secondary users / Secure Folder / work profile.
3. Enable **Developer options** (tap *Build number* 7 times) and turn on **USB debugging**.
4. On the computer, install [Android Platform Tools](https://developer.android.com/tools/releases/platform-tools),
   connect the phone, accept the debugging prompt, and run:
   ```bash
   adb shell dpm set-device-owner com.guardapp.family_screen_guard/.GuardAdminReceiver
   ```
   It should print `Success: Device owner set to package ...`.
5. Open the app once. The parent dashboard should show *"The child can't uninstall the app…"*.
6. Add the accounts back, then turn **USB debugging** and **Developer options** off.

Updates: install new APKs over the old one (no uninstall). This only works because CI signs
every build with the same key (see CI/CD). An APK signed with a different key can't be
installed while protection is on.

## Firestore Data Structure

```
users/{parentUid}/
  devices/{deviceId}/
    name, platform, isActive, linkedAt, childUid, fcmToken, protectionActive
    config/rules                  ← filterEnabled, blockedDomains, bedtime, uninstallProtection
    config/notificationSettings
    usageStats/{yyyy-MM-dd}       ← daily screen time per app
    alerts/                       ← messages from parent
  extensionRequests/  ← child's time extension requests
```

## Development

```bash
flutter pub get
flutter run -d chrome          # web
flutter build apk --debug      # Android APK
```

## CI/CD

- **Push to main** → GitHub Actions builds and deploys web to Firebase Hosting
- **Manual trigger** → GitHub Actions builds Android APK and creates GitHub Release
- APK signing: the workflow signs with the keystore in the repository secrets
  `ANDROID_KEYSTORE_BASE64` (base64 of the `.jks`, alias `upload`) and
  `ANDROID_KEYSTORE_PASSWORD`. Keep a backup of the keystore: losing it means phones with
  uninstall protection must have protection turned off before they can take a new build.

## Security

- Parents authenticate via Firebase Auth
- Firestore rules enforce per-user data isolation
- Child devices sign in anonymously and claim their device with the pairing code; they can
  read only their own device's config and write only its usage stats and status fields
- No sensitive personal data stored
