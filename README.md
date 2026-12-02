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
3. Add Device → enter device name → get pairing code

### Child Device (Android)
1. Download APK from [GitHub Releases](https://github.com/EunnaPark/family-screen-guard/releases)
2. Install APK (enable "Install from unknown sources" in settings)
3. Tap **Register as Child Device**
4. Enter the pairing code from the parent dashboard

## Firestore Data Structure

```
users/{parentUid}/
  devices/{deviceId}/
    name, platform, isActive, linkedAt
    rules/        ← blocked domains, bedtime settings
    usage/        ← daily screen time stats
    alerts/       ← messages from parent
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

## Security

- Parents authenticate via Firebase Auth
- Firestore rules enforce per-user data isolation
- Child devices access only their own device's rules (unauthenticated read for subcollections)
- No sensitive personal data stored
