# POS PRO — QA and release checklist

Status: automated checks run by CI; hardware checks intentionally reserved for the owner. Software blockers remain open until implementation and tests are complete.

## Automated quality gates
- [ ] Clean checkout package resolution verified independently.
- [ ] Flutter analyze passes with no actionable warnings.
- [ ] Full unit/widget test suite passes on the current candidate.
- [ ] Migration tests cover every supported schema upgrade.
- [ ] Financial regression tests cover totals, taxes, discounts, split payments, refunds/voids and rounding.
- [ ] Integration tests cover order → KOT → payment → inventory → reports.
- [ ] Role/permission tests cover restricted screens and sensitive actions.
- [ ] Sync tests cover pairing, branch isolation, duplicate delivery, retries, domain application and conflict resolution.
- [ ] Backup/export integrity and restore tests pass.
- [ ] Exact release candidate APK builds and is downloadable.

## Software completion blockers
- [ ] Apply accepted sync events to domain business tables transactionally.
- [ ] Connect outbox producers to all supported domain mutations.
- [ ] Implement aggregate-aware, auditable conflict resolution.
- [ ] Implement user-facing database backup/export with integrity checks.
- [ ] Implement safe restore with schema/version validation and rollback protection.
- [x] Movable floor-plan canvas with persisted positions, zoom/pan, snapping, bounds and overlap prevention.
- [ ] Complete floor-plan resize/rotation controls.
- [ ] Verify dashboard/report financial reconciliation and security boundaries.

## Hardware/manual checks — owner will perform
- [ ] Install APK on Android phone; launch, close and relaunch.
- [ ] Test responsive phone/tablet layout and accessibility.
- [ ] Print 58mm and 80mm receipts and KOTs on actual supported printers.
- [ ] Test Bluetooth, USB and LAN/Wi-Fi printer paths with actual hardware.
- [ ] Test two Android devices on the same Wi-Fi network.
- [ ] Repeat sync test using a phone hotspot.
- [ ] Test offline behavior during network interruption.
- [ ] Verify backup restore on a separate device/database.

## Release readiness
- [ ] Confirm package ID, app name, icon and version.
- [ ] Confirm signing/distribution configuration; never commit private signing keys.
- [ ] Review permissions and logs for secrets and personal data.
- [ ] Tag the verified source commit and publish the matching APK.
- [ ] Document known limitations and rollback guidance.

A green CI build is not proof of production readiness. Do not mark physical checks as passed until the owner performs them.
