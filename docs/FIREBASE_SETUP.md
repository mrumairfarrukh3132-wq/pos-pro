# POS PRO Firebase foundation

- Firebase project: `pos-pro-c4c07`
- Android package: `com.pospro.pos_pro`
- Firebase initializes silently; the existing local staff login and role permissions are unchanged.
- Anonymous Firebase Authentication creates a per-installation UID. It is not a staff identity.
- Firestore rules restrict each installation to its own `/devices/{uid}/...` namespace and deny all other access.
- Shared branch cloud replication is not enabled until secure owner-approved device pairing is implemented. Do not loosen these rules as a shortcut.
- CI writes `GOOGLE_SERVICES_JSON` only on the build runner and validates project/package identity; the JSON is not committed.
