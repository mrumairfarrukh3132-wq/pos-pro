# POS PRO

Offline-first restaurant point of sale for Android phones and tablets.

## Delivery status

The current delivery includes restaurant branding/settings, menu management, halls and tables, order taking, billing and payments, KOT workflows, shift cash management, reports, inventory, customers, username/password staff roles, local-network sync, local database backup/restore, and printer configuration.

Phase 23 adds owner-approved Firestore device pairing and branch-scoped event sync. Firestore security rules have been deployed successfully to Firebase project `pos-pro-c4c07`. The existing local staff PIN/password login remains unchanged; Firebase anonymous identity identifies an installation, not a staff member.

The app remains offline-first. Cloud sync is not a complete database replication service yet:
- Existing event producers cover checkout/sales, KOT status, and supported inventory mutations.
- Menu/catalog master-data changes, all settings, and row deletions do not yet have complete cloud outbox coverage.
- Cloud sync retries while the app is foregrounded; guaranteed OS background execution is not implemented.
- Staff PIN/password credentials and raw SQLite database files are not uploaded to cloud.
- Pairing currently requires restoring the same local database backup first; the joining device enters the pairing code manually rather than scanning the QR.

Automated Flutter analysis, the full test suite and Android release APK build passed on main commit `6d0d4fb422c04d8b1ff1d3a5a4162f05250a3e60` (GitHub Actions run `52207801865`). The release APK artifact is uploaded from this exact commit. Physical printer, phone/tablet, local network, hotspot and second-device restore checks still require real hardware.

See [final audit](docs/FINAL_AUDIT.md), [Firebase setup](docs/FIREBASE_SETUP.md), [Phase 23 cloud sync](docs/PHASE_23_CLOUD_SYNC.md), and [QA checklist](docs/QA_RELEASE_CHECKLIST.md).

## Technology

- Flutter / Dart
- SQLite local database
- Riverpod state management
- GoRouter navigation
- ESC/POS printer integration
- Firebase Authentication and Cloud Firestore for optional owner-approved cloud sync
- GitHub Actions Android release builds

## Core principles

1. Offline-first: billing and kitchen workflows must work without internet.
2. Financial integrity: money is stored as integer minor units (paisa), never floating point.
3. Auditability: financial records are voided/reversed with reasons, not silently deleted.
4. Historical accuracy: order lines snapshot item names, prices, taxes and discounts.
5. Shift traceability: every cash movement is linked to a cash drawer and active shift.
6. Multi-device networking is optional; cloud/local sync limitations and conflict handling must be understood before production use.

## Development

```sh
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release
```


Phase 30 adds branch-scoped master/operational record sync with delete events, Android WorkManager scheduling, QR camera scanning, and owner-only chunked Firestore database backups. See `docs/PHASE_30_COMPLETE_SYNC_BACKGROUND_CLOUD_BACKUP.md` for scope and platform limits.
