# POS PRO — Architecture (Phase 1)

## Application shape
Feature-first Clean Architecture. UI is separated from application logic and persistence.

Presentation (Flutter screens/widgets)
        |
Riverpod providers / application use-cases
        |
Domain entities + repository contracts
        |
Data repositories + SQLite / device adapters

## Feature boundaries
- dashboard
- billing and payments
- orders and running orders
- KOT and kitchen display
- menu and modifiers
- halls, tables and order takers
- cash drawers and shifts
- thermal printers
- inventory, recipes and suppliers
- customers and loyalty
- expenses
- reports
- users, roles and permissions
- settings, backup and synchronization

Features must not write directly into another feature's tables. Cross-feature operations go through application services / repositories.

## Offline and multi-device strategy
Single-device mode is fully local and does not require an account, internet, Firebase or paid API. Multi-device mode is an optional local Wi-Fi/hotspot service with a durable outbox, stable UUIDs, idempotent event processing and conflict review. Separate physical branches require a configured network bridge or later hosted sync; they are not magically synchronized while disconnected.

## Money and time
- Store PKR in integer minor units (paisa).
- Store timestamps as UTC ISO-8601 or integer epoch milliseconds; render in device locale/time zone.
- Persist tax/discount/price snapshots on order and bill lines.
- Never calculate money using binary floating-point values.

## Financial integrity
- Posted bills, payments and cash movements are immutable.
- Corrections use linked void, refund or reversal records with reason, actor and timestamp.
- Every cash movement belongs to one drawer and one shift.
- Shift close is idempotent and requires actual counted cash and discrepancy reason where applicable.
- No hard-delete operation for posted financial records.

## Reliability
Use SQLite transactions for order posting, payment capture, KOT creation and shift close. Add schema migrations for every database version. Backup files must include schema version and integrity metadata.
