# POS PRO — QA and release checklist

**Status:** Phase 15 started. Items are deliberately left unchecked until evidence is available.

## 1. Automated quality gates

- [ ] Run `flutter pub get` from a clean checkout.
- [ ] Run `flutter analyze --no-fatal-infos`; resolve all errors and actionable warnings.
- [ ] Run the complete `flutter test` suite.
- [ ] Add and run database migration tests from the earliest supported schema to the current schema.
- [ ] Add financial regression tests for totals, taxes, discounts, split/partial payments, refunds/voids, rounding and paisa precision.
- [ ] Add integration tests for the primary order-to-payment-to-KOT workflow.
- [ ] Add role/permission tests for restricted screens and sensitive actions.
- [ ] Add multi-device tests for pairing, branch isolation, duplicate delivery, retries, conflict resolution and applying received events to business tables.
- [ ] Build the Android release APK from the exact release candidate commit.
- [ ] Confirm the APK artifact exists, has a non-zero size, and can be downloaded.

## 2. Android device smoke test

- [ ] Install the release APK on a clean Android device.
- [ ] Launch, close and relaunch; verify local data persists.
- [ ] Verify phone layout, tablet layout, navigation, keyboard behavior and system back.
- [ ] Verify light/dark theme, text scaling, contrast, touch targets and reduced-motion behavior.
- [ ] Verify restaurant branding and settings survive restart.
- [ ] Complete a real dine-in/takeaway order, edit it, apply discount/tax, accept payment and reopen its bill history.
- [ ] Verify KOT creation, kitchen status changes, cancellation/void reasons and audit history.
- [ ] Verify shift opening, cash movements, closing count and variance.
- [ ] Verify inventory/recipe/expense and customer-balance flows where implemented.
- [ ] Verify backup and restore on a separate test database.

## 3. Hardware and network validation

- [ ] Print receipts and KOTs on supported 58 mm and 80 mm printers.
- [ ] Test each implemented Bluetooth, USB and LAN/Wi-Fi printer path with real hardware.
- [ ] Test two Android devices on the same Wi-Fi network.
- [ ] Repeat the sync test using a phone hotspot.
- [ ] Verify wrong pairing tokens and branch IDs are rejected.
- [ ] Verify incoming events are applied exactly once and conflicts have a safe, auditable resolution.
- [ ] Verify the app remains usable offline when the network disappears mid-operation.

## 4. Release readiness

- [ ] Confirm application ID, app name, launcher icon and version/build number.
- [ ] Confirm release signing configuration is suitable for the intended distribution channel; never commit private signing keys.
- [ ] Review Android permissions and remove permissions that are not needed.
- [ ] Review logs for secrets, pairing tokens, personal data and payment information.
- [ ] Prepare a concise install/upgrade guide and known-limitations list.
- [ ] Record tested device models, Android versions, printer models and test outcomes.
- [ ] Tag the verified source commit and publish the matching APK artifact.
- [ ] Keep a rollback copy of the previous verified APK and database backup guidance.

## 5. Known validation blockers at kickoff

- Multi-device sync is not yet proven end-to-end: received events have previously been recorded in the inbox without being applied to domain tables.
- Shared branch identity and robust device pairing across independently installed databases need verification.
- Conflict resolution needs to apply a deliberate local/remote resolution, not merely change a status field.
- Real printer behavior and two-device Wi-Fi/hotspot behavior require physical hardware tests.
- A successful CI APK build is not the same as a successful installation and real-world smoke test.

## Completion rule

Phase 15 is complete only when all applicable automated gates pass, all feasible Android smoke tests are recorded, hardware/network limitations are explicitly documented, and the exact release APK artifact is verified. Do not mark an unavailable physical test as passed.
