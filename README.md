# Family Screen Guard

A Flutter app for parents to monitor and manage their child's screen time.

## Features

- **Parent Dashboard** (web + Android): Add child devices, view usage, set blocked domains and bedtime
- **App rules** (device's Block tab → Apps): "+ Add app" lists the apps installed on the child
  phone (no typing), and each app gets a select box: Allowed / 15 min … 3 h per day / Blocked.
  Choosing Allowed removes the rule. The child phone checks usage every minute; once a limit is
  used up (or right away for Blocked), every DNS lookup from that app fails (Android 10+,
  identified by the app's uid), so it goes offline until midnight. YouTube, TikTok and Instagram
  are presets that also block their websites in the browser. **Web browsers (all)** limits every
  browser on the phone with one shared time, including browsers installed later. Limits need usage access on the
  child phone. Presets live in `lib/core/models/app_limits.dart`
- **Websites** (Block tab, advanced): block any domain (a pasted link like
  `https://www.example.com/page` is trimmed to `example.com`; adding one turns website blocking on); a preset app's site (youtube.com) also
  shows that app as Blocked under Apps, and changing the app's rule removes the site, so the two
  never disagree. The Usage tab only shows usage, with each
  app's rule next to it
- **Bypass protection**: while the filter runs, encrypted-DNS services (Chrome "Secure DNS",
  Android "Private DNS", Firefox DoH) are refused so they can't route around blocks, and DNS
  answers are cached briefly (not at all while an app is cut off) so a blocked app can't reuse
  another app's lookup. Advanced (device-owner) protection also locks the Private DNS setting
- **Usage history** (Usage tab): daily screen time for the last 7 or 30 days as a bar chart;
  tap a day to see its apps, or see per-app totals for the whole period. The child phone
  uploads usage every 15 minutes in the background (while the filter runs) and saves the
  previous day's final totals after midnight, so history is complete even when the app is closed
- **"Time's up" screen**: while an app is over its limit (or blocked), opening it shows a
  full-screen "time's up" page and sends the child home, and the app is stopped in the
  background so an already-loaded video can't keep playing. Its internet stays cut too. Needs
  "Display over other apps" (a step in the child's setup checklist)
- **Time left** on the child's phone: a "Today's time" card shows screen time today and, for
  each limited app, how much is used and left, from the same calculation the blocker uses. The
  parent's Apps list also shows the time left
- **Survives restarts**: the filter starts again by itself after the phone reboots or the app
  is updated (only if the parent's rules want it on). As a backup the setup checklist asks for
  Android's "Always-on VPN", so Android itself starts the filter at boot and restarts it if
  it's killed. If the VPN permission was removed, the
  phone shows a notification asking to open the app
- **Setup checklist** on the child phone: one button walks through the filter (VPN), usage access,
  notifications and uninstall protection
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
3. Add Device → enter device name → a pairing QR code appears (reopen it later with the QR icon on the device card).
   Each QR code works once and expires after 15 minutes; tap **New code** for another.

### Child Device (Android)
1. Download APK from [GitHub Releases](https://github.com/EunnaPark/family-screen-guard/releases)
2. Install APK (enable "Install from unknown sources" in settings)
3. Tap **Register as Child Device** → **Scan QR Code** and point the camera at the parent's screen
   (or paste the text code shown under the QR)

### Uninstall Protection

**Basic (one tap, no computer):** on the child phone, open the app and tap
**Turn on protection → Activate**. The app becomes a *device admin*:

- it can't be uninstalled, force-stopped or have its data cleared
- to remove it, the child must first switch it off under Settings → Security → Device admin apps.
  The dashboard then shows *"Uninstall protection was switched off on the phone"*
- disconnecting the filter's VPN in Settings also shows a warning
- while the filter or bedtime is on, the phone checks in every 15 minutes; after 2 hours of
  silence the dashboard warns that the phone is off, offline, or the app was removed

Warnings appear on the dashboard device card and the device's Block tab. They aren't pushed
to the parent's phone; that would need Cloud Functions (Firebase Blaze plan).

Tip: for extra safety, turn on **Always-on VPN** for Family Screen Guard in the child's
Settings → Network → VPN (gear icon). The child can switch it off again, but it keeps the filter
running after restarts.

The parent's **Uninstall Protection** switch (device's Block tab) controls it: turning it off,
or deleting the device, turns the protection off so the app can be uninstalled.

**Advanced (device owner, needs a computer):** additionally locks the VPN on and blocks
factory reset from Settings, safe mode, extra users and clock changes. It can't be undone from
Settings at all.

1. Install and pair the app as above.
2. On the phone: **Settings → Accounts** — remove *every* account (Google, Samsung, …).
   Android refuses device-owner setup while any account exists. Add them back in step 6.
   Also remove any secondary users / Secure Folder / work profile.
3. Enable **Developer options** (tap *Build number* 7 times) and turn on **USB debugging**.
4. On the computer, install [Android Platform Tools](https://developer.android.com/tools/releases/platform-tools),
   connect the phone, accept the debugging prompt, and run:
   ```bash
   adb shell dpm set-device-owner com.guardapp.family_screen_guard/.GuardAdminReceiver
   ```
5. Open the app once.
6. Add the accounts back, then turn **USB debugging** and **Developer options** off.

Updates: install new APKs over the old one (no uninstall). This only works because CI signs
every build with the same key (see CI/CD).

## Firestore Data Structure

```
users/{parentUid}/
  devices/{deviceId}/
    name, platform, isActive, linkedAt, childUid, fcmToken,
    protectionActive, lastSeen, tamperedAt, tamperReason   ← written by the child phone
    config/rules                  ← filterEnabled, blockedDomains, bedtime, uninstallProtection,
                                    dailyLimits {presetId: minutes}, appLimits [{package, name, minutes}]
                                    (minutes 0 = blocked all day)
    deviceInfo/apps               ← installed apps reported by the child phone (for the app picker)
    config/notificationSettings
    usageStats/{yyyy-MM-dd}       ← daily screen time per app (the usage history)
    alerts/                       ← messages from parent
  extensionRequests/  ← child's time extension requests
```

## Development

```bash
flutter pub get
flutter run -d chrome          # web
flutter build apk --debug      # Android APK
```

To try the parent page against the local Firebase emulators (auth on 9099, Firestore on 8085)
instead of the real project, build with `--dart-define=USE_EMULATOR=true`. Normal builds never
set it.

### Security rules tests

`firestore-tests/` checks `firestore.rules` against the Firestore emulator (pairing tokens,
child/attacker access, installed-apps list). Needs Node and Java:

```bash
cd firestore-tests && npm install && npm test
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
- Child devices sign in anonymously and claim their device with a one-time pairing token
  (random, parent-readable only, expires in 15 minutes, deleted when used); they can
  read only their own device's config and write only its usage stats and status fields
- No sensitive personal data stored
