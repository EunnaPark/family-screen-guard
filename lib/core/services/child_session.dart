import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// A scanned pairing code: `parentUid:deviceId:token`.
class PairingCode {
  const PairingCode(this.parentUid, this.deviceId, this.token);

  final String parentUid;
  final String deviceId;
  final String token;

  /// Null if [raw] isn't a pairing code (e.g. some other QR code).
  static PairingCode? tryParse(String raw) {
    final parts = raw.trim().split(':');
    if (parts.length != 3) return null;
    final [parentUid, deviceId, token] = parts;
    if (parentUid.length < 20 || deviceId.isEmpty || token.length < 20) return null;
    return PairingCode(parentUid, deviceId, token);
  }
}

/// Signs the child phone in anonymously and claims its device doc with the one-time
/// token from the QR code, so Firestore rules let this phone (and only this phone) read
/// its rules and write usage.
/// Throws a [FirebaseException] (permission-denied) if the code is wrong, used or expired.
Future<void> claimChildDevice(PairingCode code) async {
  final auth = FirebaseAuth.instance;
  final user = auth.currentUser ?? (await auth.signInAnonymously()).user!;
  await FirebaseFirestore.instance
      .collection('users')
      .doc(code.parentUid)
      .collection('devices')
      .doc(code.deviceId)
      .update({
    'childUid': user.uid,
    'pairingClaim': code.token,
    'pairingToken': FieldValue.delete(),
  });
}
