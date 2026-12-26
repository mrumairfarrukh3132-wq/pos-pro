# POS PRO — final audit snapshot

This audit is based on source inspection of the phase-16-completion-batch branch. It is not a claim that physical-device tests have passed.

## Implemented source areas observed
- Offline SQLite database and schema, restaurant profile, menu/category/variant/modifier records.
- Dine-in/takeaway/delivery checkout, integer-minor-unit billing calculations, split payments, tax/service charge, bill snapshots and KOT generation.
- Cash drawers, shifts, cash movements, PIN hashing and audit records.
- Inventory ingredients, recipes, stock movements, suppliers, purchases and expenses.
- Customers, loyalty transactions, staff roles/permissions, reports, kitchen departments and printer profiles.
- Local-network sync transport, branch/device records, inbox/outbox/conflict tables.
- Flutter CI analysis, tests and release APK build.

## Defects corrected in this consolidated audit patch
- Checkout was awarding customer loyalty points twice for the same bill; duplicate award block removed.
- Menu variants and add-ons were saved but were not selectable during checkout; selection, price calculation, order-item modifier snapshots and bill line totals are now wired.
- Checkout now validates an active shift in the same branch, customer branch ownership, and table availability/branch ownership inside the transaction.
- Cart and payment totals use BigInt for range checking before conversion to the supported integer minor-unit amount.

## Known incomplete requirements / release blockers
- Sync currently accepts events into the inbox but does not apply them to domain tables. There are no verified domain event producers for the full order, bill, KOT, inventory, customer and shift workflows. Do not use this transport as production replication yet.
- Sync pairing is based on manually copying a token/address; a shared branch ID and independent-device provisioning process are not fully implemented.
- Conflict resolution currently changes conflict status only; it does not apply the selected local/remote domain payload.
- Backup/restore has a history table but no complete user-facing export, integrity verification and restore workflow.
- Table management is a grid of cards; persisted x/y/width/height/rotation are not exposed through a movable floor-plan editor.
- Real Bluetooth, BLE, USB and LAN printer compatibility remains unverified without physical printer hardware.
- No verified two-device Wi-Fi/hotspot end-to-end test has been performed.
- Android install/relaunch, tablet layout, accessibility, real receipt/KOT printing and restore-on-test-database checks require physical-device validation.
- Further integration coverage is required for the full order → KOT → payment → inventory → reports lifecycle, migration upgrades, refunds/voids and authorization boundaries.

## Release rule
A green CI run proves only that the checked source analyzes, its automated tests pass, and the configured APK build succeeds. It does not prove the incomplete requirements above. POS PRO must not be marked fully complete or production-ready until each applicable blocker is implemented and verified or explicitly excluded from the agreed product scope.
