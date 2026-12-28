# POS PRO — software completion audit

This audit distinguishes implemented source and automated tests from the CI result and owner-side hardware checks.

## Implemented in this software batch
- Added SQLite schema v5 with durable inbox payloads so received events can be applied after transport receipt.
- Incoming supported snapshots are validated against the paired branch and an explicit table allowlist, preflighted for conflicts, and applied in a database transaction.
- Sender acknowledgements are returned only after domain application. Duplicate event IDs remain idempotent; a previously applied event can be acknowledged on retry.
- Added supported outbox producers for checkout order/bill/payment/KOT/recipe-stock snapshots, KOT status changes, and inventory ingredient, stock, supplier, purchase, recipe and expense changes.
- Added conflict review actions: keep the local record or explicitly apply the received snapshot. Remote selection updates the domain rows and marks the inbox event applied; local selection retains the local data and acknowledges the resolved event.
- Added database backup validation and rollback-safe restore service, with real SQLite integration tests for successful restore, invalid backup rejection and rollback after reopen failure.
- Extracted ordered schema migrations and added a v1-to-v5 migration regression test.
- Added salted PIN hash verification regression tests.
- Fixed the dashboard widget lifecycle issue: Riverpod invalidation no longer runs from `initState`.
- Added an end-to-end checkout regression test covering integer-paisa total, full payment, KOT creation, recipe stock deduction and the transactional sync outbox. Existing billing and shift-cash calculation tests remain part of the suite.

## Important sync safeguards and limits
- Sync is for devices operating against the same branch identity. Cross-branch payloads are rejected.
- The receiver checks foreign-key dependencies; nullable references absent on the receiving device are cleared, while missing required dependencies keep the event pending instead of acknowledging incomplete data.
- Conflicting records are not silently overwritten. An owner must choose local or received data in the Sync Conflicts section.
- Supported producers cover the current repository mutation paths listed above. Any future/new business mutation must enqueue its own snapshot in the same transaction.
- The local-network transport still needs owner-side two-device testing on shared Wi-Fi and hotspot. Automated FFI tests do not prove real device networking.

## Hardware/manual validation reserved for owner
- Android install/relaunch and phone/tablet usability.
- 58/80mm receipt and KOT printing over Bluetooth, USB and LAN/Wi-Fi.
- Two-device pairing and sync over shared Wi-Fi and phone hotspot.
- Restore a backup on a separate physical device.

## Release rule
Do not call the release verified until the exact commit's Flutter analysis, full automated tests and Android release APK build all pass. Passing CI does not certify physical printer, Android-device or real-network hardware behavior.


## Role-based order taking and QR self-ordering — implementation note

The current main branch contains username/password staff sessions and role-specific routing:
- Order Taker / Waiter accounts have `orders.create` and can create table orders that are sent directly to kitchen KOT without a bill.
- Kitchen accounts have `kot.manage` only. Their navigation is limited to KOT and logout, and KOT progress is forward-only (Pending → Preparing → Ready → Served). Kitchen station administration is a separate permission.
- Cashiers can settle open waiter and QR orders from Open Orders & Billing, including partial payments. Full settlement completes the order and releases the table when no other open orders remain.
- A customer QR token is generated per table. The POS can host a local HTTP menu on port 8787 over Wi-Fi/hotspot. The customer device must be on the same local network, and the POS app must remain running.
- QR orders are table-bound, validated against the live menu and current price, sent to kitchen KOT, and protected by a per-form request ID against accidental duplicate submission. The customer page has no cancel or edit operation and presents the final-order warning in Urdu and English.
- On an empty branch, sample accounts are created for Owner, Waiters, Kitchen and Cashier. The first-run owner account is username `owner` with temporary password `12345678`; change it immediately after first login. Staff passwords must be changed/reset before live trading.

These additions still require a fresh CI Analyze/test/release build on the current branch and physical-device validation of local Wi-Fi/hotspot reachability.

## Later integrated delivery phases (25–29)

- Pending Orders is the primary workflow replacing the old Tables & Hall bottom-navigation shortcut; open orders can be completed and paid from the pending-orders flow.
- Kitchen tickets show the order-taker identity and include cancellation status handling; bill settlement supports discount and cancellation controls subject to permissions.
- Menu item/category tiles are touch-friendly and configurable in the billing workspace.
- The hall setup is intentionally simplified to hall records and table counts; the former draggable floor-plan editor is not part of the current design.
- Billing layout settings allow menu tile density/size, bill panel placement, panel extent and menu-box ordering to be adjusted and persisted locally.
- Demo data seeding has been removed. The schema-v10 cleanup migration deletes only rows belonging to branches explicitly marked with the known seeded-demo marker; genuine business data and settings are preserved.

## Current automated delivery evidence

The main-branch GitHub Actions run `52207801865` completed successfully: Flutter analysis, full tests, Android release APK build and artifact upload all passed. The uploaded `pos-pro-release-apk` artifact is associated with the verified source commit before the documentation-only audit update. Physical Android, thermal printer, Wi-Fi/hotspot and second-device checks remain owner-side tasks and are not claimed as passed.
