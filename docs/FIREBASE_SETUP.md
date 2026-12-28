# POS PRO Firebase setup

- Firebase project: `pos-pro-c4c07`
- Android package: `com.pospro.pos_pro`
- Firebase initializes silently; the existing local staff PIN/password login and role permissions are unchanged.
- Anonymous Firebase Authentication creates a per-installation UID. It is not a staff identity.
- Cloud pairing uses owner-controlled membership and branch-scoped Firestore events. Unauthenticated access is denied.
- Firestore security rules are configured in `firestore.rules` and were successfully deployed through the GitHub Actions workflow **Deploy POS PRO Firestore Rules**.
- The Firebase project must have Cloud Firestore created and the **Anonymous** sign-in provider enabled in Firebase Console → Authentication → Sign-in method.
- CI writes `GOOGLE_SERVICES_JSON` only on the build runner and validates project/package identity; the JSON is not committed.
- The deployment workflow reads the GitHub repository secret `FIREBASE_SERVICE_ACCOUNT_POS_PRO`. Never paste service-account JSON or private keys into chat, source files, issues or logs. If a key is exposed, revoke it and replace the GitHub secret with a newly generated key.

## Pairing prerequisites

1. Create the restaurant database on the owner phone and export a local backup.
2. Restore that same backup on the additional phone(s), preserving business and branch IDs.
3. On the owner phone, open Branches & device sync and claim cloud ownership.
4. Create a short-lived invitation, then enter its code on the joining device.
5. Approve the pending request on the owner phone.
6. Trigger Sync cloud now on both devices.

The joining device currently enters the pairing code manually; QR scanning is not implemented. Cloud sync does not transfer staff PIN/password credentials or raw SQLite backups. It retries while the app is foregrounded and is not a guaranteed background service.
