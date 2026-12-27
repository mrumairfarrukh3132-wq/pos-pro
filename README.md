# POS PRO

Offline-first restaurant point of sale for Android phones and tablets.

## Delivery status

POS PRO is under active completion. Phase 18 adds a movable hall floor plan and local database backup/restore UI. It is not yet production-complete.

- Billing, menu, KOT, shifts, reports, inventory, customers, security and printer configuration are present in source; end-to-end regression coverage is still being expanded.
- Local sync transport is implemented, but received events are not yet applied to business records and outbox producers are not fully connected. Do not rely on it for production replication.
- Backup/export and restore code is implemented with integrity/schema validation and rollback protection; automated and physical restore validation remains open.
- Real printer, phone/tablet and two-device network tests are reserved for owner-side hardware validation.

See [final audit](docs/FINAL_AUDIT.md) and [QA checklist](docs/QA_RELEASE_CHECKLIST.md).

## Technology

- Flutter / Dart
- SQLite local database
- Riverpod state management
- GoRouter navigation
- ESC/POS printer integration
- GitHub Actions Android release builds

## Core principles

1. Offline-first: billing and kitchen workflows must work without internet.
2. Financial integrity: money is stored as integer minor units (paisa), never floating point.
3. Auditability: financial records are voided/reversed with reasons, not silently deleted.
4. Historical accuracy: order lines snapshot item names, prices, taxes and discounts.
5. Shift traceability: every cash movement is linked to a cash drawer and active shift.
6. Multi-device networking is optional and must not be considered production-ready until domain replication is verified.

## Development

```sh
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release
```
