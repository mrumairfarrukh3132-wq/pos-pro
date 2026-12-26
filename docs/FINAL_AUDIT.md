# POS PRO — Phase 18 audit snapshot

This audit separates source-level completion from CI and hardware validation. No physical printer or second-device test is claimed.

## Software implemented in Phase 18
- Added a zoomable, pannable hall floor-plan canvas using persisted SQLite table geometry.
- Added drag-to-move with 10-pixel snapping, boundary validation and rectangle overlap prevention.
- New tables receive initial floor-plan positions; the existing grid view remains available.
- Added table rotate, increase-size and decrease-size controls with layout validation.
- Added pure floor-plan geometry regression tests.
- Added an owner-only Backup & Restore screen reachable from the dashboard.
- Backup export checkpoints SQLite WAL and saves a local database file.
- Restore validates SQLite integrity, schema version and required tables before replacing the database; a rollback copy is retained if reopening fails.
- Added idempotent database close handling for safe restore/reopen.

## Software blockers still open
- Sync transport receives/stores event envelopes in the inbox; there is no complete, verified domain event application pipeline.
- Outbox producers are not comprehensively connected to order, bill, KOT, stock, customer and shift mutations.
- Conflict resolution does not yet apply a selected local/remote domain record.
- Backup/restore implementation still needs automated integration tests and owner-side restore verification.
- Full order → KOT → payment → inventory → report integration tests, migration-upgrade tests and authorization regression tests remain required.
- Floor-plan geometry uses rectangular collision bounds; rotated-table visual bounds and fine-grained resize handles are not yet implemented.

## Hardware/manual validation reserved for owner
- Android install/relaunch and phone/tablet usability.
- 58/80mm receipt and KOT printing over Bluetooth, USB and LAN/Wi-Fi.
- Two-device sync over shared Wi-Fi and phone hotspot, after the software sync pipeline is completed.
- Restore a backup on a separate test device/database.

## Release rule
A passing CI run means only the checked source analyzes, automated tests pass and the configured APK build succeeds. It does not certify untested restore behavior, incomplete sync features or any physical hardware test.
