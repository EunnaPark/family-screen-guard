import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Signs the child phone in anonymously and claims its device doc, so Firestore rules
/// let this phone (and only this phone) read its rules and write usage.
/// Throws a [FirebaseException] if the device doesn't exist or the code is wrong.
Future<void> claimChildDevice({
  required String parentUid,
  required String deviceId,
}) async {
  final auth = FirebaseAuth.instance;
  final user = auth.currentUser ?? (await auth.signInAnonymously()).user!;
  await FirebaseFirestore.instance
      .collection('users')
      .doc(parentUid)
      .collection('devices')
      .doc(deviceId)
      .update({'childUid': user.uid});
}
