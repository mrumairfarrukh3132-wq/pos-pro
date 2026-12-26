# POS PRO — QA and release checklist

Status: hardware checks are reserved for the owner. Software checks remain open until the current commit passes CI and required regression tests.

## Automated quality gates
- [ ] Clean checkout package resolution verified independently.
- [ ] Flutter analyze passes with no actionable warnings.
- [ ] Full unit/widget test suite passes on the current candidate.
- [ ] Migration tests cover every supported schema upgrade.
- [ ] Financial regression tests cover totals, taxes, discounts, split payments, refunds/voids and rounding.
- [ ] Integration tests cover order → KOT → payment → inventory → reports.
- [ ] Role/permission tests cover restricted screens and sensitive actions.
- [ ] Sync tests cover pairing, branch isolation, duplicate delivery, retries, domain application and conflict resolution.
- [ ] Backup/export integrity and restore integration tests pass.
- [ ] Exact release candidate APK builds and is downloadable.

## Software implementation status
- [ ] Apply accepted sync events to domain business tables transactionally.
- [ ] Connect outbox producers to all supported domain mutations.
- [ ] Implement aggregate-aware, auditable conflict resolution.
- [x] Add user-facing database backup/export with SQLite integrity and schema checks.
- [x] Add safe restore flow with validation, database reopen and rollback copy.
- [x] Movable floor-plan canvas with persisted positions, zoom/pan, snapping, bounds and overlap prevention.
- [x] Table rotate and size adjustment controls.
- [ ] Verify backup/restore using automated integration tests.
- [ ] Verify dashboard/report financial reconciliation and security boundaries.

## Hardware/manual checks — owner will perform
- [ ] Install APK on Android phone; launch, close and relaunch.
- [ ] Test responsive phone/tablet layout and accessibility.
- [ ] Print 58mm and 80mm receipts and KOTs on actual supported printers.
- [ ] Test Bluetooth, USB and LAN/Wi-Fi printer paths with actual hardware.
- [ ] Test two Android devices on the same Wi-Fi network after domain sync is complete.
- [ ] Repeat network test using a phone hotspot.
- [ ] Test offline behavior during network interruption.
- [ ] Verify backup restore on a separate device/database.

## Release readiness
- [ ] Confirm package ID, app name, icon and version.
- [ ] Confirm signing/distribution configuration; never commit private signing keys.
- [ ] Review permissions and logs for secrets and personal data.
- [ ] Tag the verified source commit and publish the matching APK.
- [ ] Document known limitations and rollback guidance.

A green CI build is not proof of production readiness. Do not mark physical checks as passed until the owner performs them.
