# Phase 24 — Shared order interface and role-based access

## Required behavior
- Owner, cashier, order taker, and customer ordering use the same order-entry/billing interface. Roles determine capabilities, not a separate order-entry UI.
- Customer and order-taker accounts cannot apply discounts or cancel/void submitted orders. These restrictions must be enforced in both UI and repository/service methods.
- Kitchen accounts can access only the KOT section and update ticket status; they cannot enter billing, view management navigation, or access other modules.
- Owner can create users with a unique login username, initial password, and role.
- Each account can change its own password, including the owner.
- First-run owner credentials are username `owner`, password `12345678`; this is a one-time bootstrap credential and must be changed by the owner after setup.
- Preserve existing local data, staff accounts, password hashes where possible, and the current offline login model.

## Changes in this branch so far\n- Added schema v7 username migration while preserving existing user records.\n- Added first-run owner bootstrap (`owner` / `12345678`) when no active staff account exists.\n- Login now authenticates by username and password; owner-created staff accounts include a username.\n- Billing checkout requires cashier sales permission; non-zero discounts require explicit `sales.discount` permission.\n- Shared order submission accepts either `orders.create` or `sales.create` and does not require a separate waiter profile.
- The billing route now accepts the order-creation permission so cashier/order-taker/customer accounts can share the same screen.
- Order-taker and customer role logins route to the shared billing interface.
- A Customer role preset with order-creation permission is available.
- Kitchen navigation remains limited to KOT.

## Latest fixes after first CI feedback
- Rebuilt the security repository from the verified Phase 23 baseline to eliminate duplicate method declarations.
- Rebuilt the order-entry repository from the verified baseline to eliminate malformed duplicate code and apply shared role authorization cleanly.
- Updated the waiter-account creation flow to request and save a username.
- Updated checkout integration fixtures to include the cashier role permission required by the repository guard.

## Remaining implementation and verification
- Add username-based login and a safe, idempotent first-run owner bootstrap with a database migration.
- Add an explicit customer account provisioning path.
- Hide discount controls for roles without `sales.discount` and enforce the same rule in the billing repository.
- Enforce order cancellation restrictions in the repository and all UI entry points.
- Verify KOT status transitions are the only kitchen write operations.
- Add regression tests for role matrix, default-owner bootstrap, password changes, discounts, and cancellation.
- Run Flutter analyze, all tests, and Android release APK CI before marking this phase complete.

No item above is considered complete merely because it is listed here; only tested implementation is accepted.
