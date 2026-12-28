# Phase 30 — Complete data sync, background sync and cloud database backup

## Delivered in this phase

- SQLite change-log triggers capture inserts, updates and hard deletes for branch-owned restaurant data.
- Tracked data includes business/branch profile, branch settings, menu categories/items/variants/modifiers/prices, halls/tables, order takers, customers, kitchen departments, printer profiles, ingredients, recipes, suppliers, purchases, expenses, orders, KOT, bills, payments, refunds and related records.
- Each change is captured with its row image in the same local SQLite transaction. A durable outbox event is created before the change-log entry is marked queued.
- Incoming events are checked against branch ownership. Deletes compare the received old row with the local row and become a sync conflict if the record changed locally after the delete was made.
- Remote database applies disable local change triggers to prevent event echo loops.
- Cloud sync and local Wi-Fi sync both drain the same change log/outbox.
- Android WorkManager schedules network-constrained periodic sync with a 15-minute minimum interval. Foreground sync remains enabled as well.
- Owner-only cloud database backups use gzip-compressed, checksummed Firestore document chunks. This does not require Firebase Storage.
- Cloud restore verifies owner, branch, chunk sequence, compressed checksum, SQLite integrity, schema compatibility, and the business/branch identity before replacing the current database. Existing rollback restore behavior is retained.
- Pairing screen supports scanning the owner QR code with the camera and still permits manual code entry.
- Firestore rules protect cloud backups and their chunks so only the registered business owner can read/write them. Rules deploy automatically on main when this rules file changes.

## Data deliberately not synced as ordinary events

- Staff user records, password/PIN hashes, roles, permissions, audit records, cash shifts and cash-drawer session transactions are intentionally excluded from device-to-device event sync. Staff accounts and shift sessions remain local to each installation.
- Local file assets referenced by a menu image path, receipt path or logo path are not uploaded by the row sync. The database metadata syncs; those files remain device-local.
- New branch provisioning still follows the existing owner-approved pairing workflow; this change synchronizes data for an already paired branch.

## Background execution limits

- Android WorkManager's periodic interval cannot be configured below 15 minutes. The operating system may defer a run because of battery optimization, Doze mode, connectivity, or device load.
- Android force-stop prevents scheduled jobs from running until the user launches the app again. This is a platform restriction, not a POS PRO guarantee.
- Foreground sync still retries while the app is open and on app resume.

## Cloud backup limits and handling

- Cloud backup uses Firestore document chunks, not Cloud Storage. Current safety limits: 80 MB original SQLite file and 24 MB compressed file.
- Backups are owner-only and branch-filtered in the restore picker. They contain the complete SQLite database, including local staff credential hashes, so access must remain restricted to the registered owner and Firebase project administrators.
- A cloud backup must be created/restored by the registered cloud owner. A paired member device cannot upload or restore full database backups. The current Firebase anonymous owner identity is installation-scoped; clearing app data or reinstalling can lose that owner identity, so retain the owner installation and a separate local backup until an account-based recovery flow is added.
- Restore replaces the local SQLite database. Make a current local backup before restoring.

## Verification required

- CI runs Flutter analyze, all automated tests and a release APK build.
- Physical Android camera permission/QR scanning, printer connection and paper output, hotspot/local Wi-Fi transfer, and two-device real-world data reconciliation still require acceptance testing on actual phones/printers.
