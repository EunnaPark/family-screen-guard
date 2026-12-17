import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, getDoc, setDoc, updateDoc, deleteDoc, deleteField, Timestamp, serverTimestamp } from 'firebase/firestore';
import { readFileSync } from 'node:fs';

const env = await initializeTestEnvironment({
  projectId: 'demo-fsg',
  firestore: { rules: readFileSync(process.argv[2] ?? "../firestore.rules", 'utf8'), host: '127.0.0.1', port: 8085 },
});
const P = 'parentUid_aaaaaaaaaaaaaaaaaaaa', D = 'dev1';
const devPath = `users/${P}/devices/${D}`;
const TOKEN = 'tok_secret_aaaaaaaaaaaaaaaaaa';
const inMin = (m) => Timestamp.fromMillis(Date.now() + m * 60000);

async function seed(extra = {}) {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, devPath), { name: 'Ella', pairingToken: TOKEN, pairingExpiresAt: inMin(15), ...extra });
    await setDoc(doc(db, `${devPath}/config/rules`), { filterEnabled: true });
    await setDoc(doc(db, `users/${P}/devices/other/config/rules`), { filterEnabled: true });
  });
}
const db = (uid) => env.authenticatedContext(uid).firestore();
const claim = (uid, token) =>
  updateDoc(doc(db(uid), devPath), { childUid: uid, pairingClaim: token, pairingToken: deleteField() });

let failed = 0;
async function t(name, fn) {
  try { await fn(); console.log('PASS', name); } catch (e) { failed++; console.log('FAIL', name, e.message); }
}

await seed();
await t('attacker cannot read device doc (token stays secret)', () => assertFails(getDoc(doc(db('attacker'), devPath))));
await t('claim without token fails', () => assertFails(updateDoc(doc(db('attacker'), devPath), { childUid: 'attacker' })));
await t('claim with wrong token fails', () => assertFails(claim('attacker', 'guess_aaaaaaaaaaaaaaaaaaaaaa')));
await t('claim that keeps the token fails', () => assertFails(updateDoc(doc(db('child'), devPath), { childUid: 'child', pairingClaim: TOKEN })));
await t('claim for someone else fails', () => assertFails(updateDoc(doc(db('child'), devPath), { childUid: 'other', pairingClaim: TOKEN, pairingToken: deleteField() })));
await t('claim with correct token succeeds', () => assertSucceeds(claim('child', TOKEN)));
await t('used token cannot be replayed', () => assertFails(claim('attacker', TOKEN)));
await t('paired child reads its rules', () => assertSucceeds(getDoc(doc(db('child'), `${devPath}/config/rules`))));
await t('attacker cannot read rules', () => assertFails(getDoc(doc(db('attacker'), `${devPath}/config/rules`))));
await t('child cannot read another device', () => assertFails(getDoc(doc(db('child'), `users/${P}/devices/other/config/rules`))));
await t('child reports status', () => assertSucceeds(updateDoc(doc(db('child'), devPath), { protectionActive: true, lastSeen: serverTimestamp(), fcmToken: 'x' })));
await t('child cannot hand device to another uid', () => assertFails(updateDoc(doc(db('child'), devPath), { childUid: 'attacker' })));
await t('child cannot set its own pairing token', () => assertFails(updateDoc(doc(db('child'), devPath), { pairingToken: 'mine_aaaaaaaaaaaaaaaaaaaa', pairingExpiresAt: inMin(60) })));
await t('child cannot rename device', () => assertFails(updateDoc(doc(db('child'), devPath), { name: 'x' })));
await t('attacker cannot write status', () => assertFails(updateDoc(doc(db('attacker'), devPath), { lastSeen: serverTimestamp() })));
const apps = { apps: [{ package: 'com.google.android.youtube', name: 'YouTube' }] };
await t('paired child reports installed apps', () => assertSucceeds(setDoc(doc(db('child'), `${devPath}/deviceInfo/apps`), apps)));
await t('parent reads installed apps', () => assertSucceeds(getDoc(doc(db(P), `${devPath}/deviceInfo/apps`))));
await t('attacker cannot read installed apps', () => assertFails(getDoc(doc(db('attacker'), `${devPath}/deviceInfo/apps`))));
await t('attacker cannot write installed apps', () => assertFails(setDoc(doc(db('attacker'), `${devPath}/deviceInfo/apps`), apps)));
await t('child cannot delete installed apps', () => assertFails(deleteDoc(doc(db('child'), `${devPath}/deviceInfo/apps`))));
await t('child cannot add extra fields to installed apps', () => assertFails(setDoc(doc(db('child'), `${devPath}/deviceInfo/apps`), { ...apps, childUid: 'x' })));
await t('child cannot write other deviceInfo docs', () => assertFails(setDoc(doc(db('child'), `${devPath}/deviceInfo/other`), apps)));
await t('child cannot write its own rules', () => assertFails(setDoc(doc(db('child'), `${devPath}/config/rules`), { filterEnabled: false })));
const day = { apps: { com_x: { name: 'X', package: 'com.x', minutes: 5 } }, totalMinutes: 5, updatedAt: serverTimestamp() };
await t('child writes a usage day', () => assertSucceeds(setDoc(doc(db('child'), `${devPath}/usageStats/2026-12-16`), day)));
await t('parent reads usage history', () => assertSucceeds(getDoc(doc(db(P), `${devPath}/usageStats/2026-12-16`))));
await t('attacker cannot read usage', () => assertFails(getDoc(doc(db('attacker'), `${devPath}/usageStats/2026-12-16`))));
await t('child cannot write usage under a non-date id', () => assertFails(setDoc(doc(db('child'), `${devPath}/usageStats/junk`), day)));
await t('child cannot add extra usage fields', () => assertFails(setDoc(doc(db('child'), `${devPath}/usageStats/2026-12-17`), { ...day, childUid: 'x' })));
await t('child cannot delete usage history', () => assertFails(deleteDoc(doc(db('child'), `${devPath}/usageStats/2026-12-16`))));
await t('parent full access', () => assertSucceeds(updateDoc(doc(db(P), devPath), { pairingToken: 'new_aaaaaaaaaaaaaaaaaaaaaa', pairingExpiresAt: inMin(15) })));
await t('re-pair with new token moves device to new phone', () => assertSucceeds(claim('child2', 'new_aaaaaaaaaaaaaaaaaaaaaa')));

await seed({ pairingExpiresAt: inMin(-1) });
await t('expired token fails', () => assertFails(claim('child', TOKEN)));

await env.cleanup();
console.log(failed ? `${failed} FAILED` : 'ALL PASSED');
process.exit(failed ? 1 : 0);
