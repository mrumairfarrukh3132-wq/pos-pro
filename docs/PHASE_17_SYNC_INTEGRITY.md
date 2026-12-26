# POS PRO Phase 17 — Sync transport integrity

## Delivered
- Automatically enroll a previously unseen sender on first authenticated contact, while rejecting a sender ID already bound to a different branch.
- Validate event identity, aggregate identity, ISO-8601 creation time, JSON-object payload shape, and a 128 KiB per-event payload ceiling at both transport and repository boundaries.
- Reject duplicate event IDs inside one batch and reject a device attempting to send events to itself.
- Keep inbox insertion transactional and idempotent for already received event IDs.
- Add transport regression tests for duplicate IDs and non-object payload rejection.

## Explicitly not complete
This phase hardens the local Wi-Fi/hotspot transport and inbox acceptance only. It does not yet apply received orders, bills, KOT, menu, inventory, or other business aggregates to their domain tables. Outbox event producers are also not yet wired across the domain repositories, and conflict resolution still requires an aggregate-specific merge/apply design. Therefore multi-device business synchronization is not production-complete. Two-device physical network verification remains outstanding.
