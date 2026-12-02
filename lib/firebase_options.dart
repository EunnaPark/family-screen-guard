import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError('Platform not supported');
    }
  }

  // TODO: replace appId with the value from Firebase Console → Project settings → Web app
  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyDHomKrjUmtJH7bc2aRWH8vL8ff0Sz4AHc',
    appId: 'REPLACE_WITH_WEB_APP_ID',
    messagingSenderId: '328496570364',
    projectId: 'family-screen-guard-78551',
    authDomain: 'family-screen-guard-78551.firebaseapp.com',
    storageBucket: 'family-screen-guard-78551.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDHomKrjUmtJH7bc2aRWH8vL8ff0Sz4AHc',
    appId: '1:328496570364:android:2f70bf40645f3f5eb15c79',
    messagingSenderId: '328496570364',
    projectId: 'family-screen-guard-78551',
    storageBucket: 'family-screen-guard-78551.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyCOAq34FXXXwmLI_ovSGC9KNMWiUAj-n10',
    appId: '1:328496570364:ios:b69549697e1e1a08b15c79',
    messagingSenderId: '328496570364',
    projectId: 'family-screen-guard-78551',
    storageBucket: 'family-screen-guard-78551.firebasestorage.app',
    iosBundleId: 'com.guardapp.familyScreenGuard',
  );
}
