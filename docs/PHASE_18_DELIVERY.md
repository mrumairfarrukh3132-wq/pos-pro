# Phase 18 delivery note

This candidate adds the movable hall floor plan and local SQLite backup/restore UI. The backup flow validates SQLite integrity, schema version and core table presence before restore, and keeps a rollback copy. CI on the exact current branch head must pass before this code is considered verified.

Sync domain event application, outbox producer wiring and conflict application remain open software blockers. Printer and two-device network testing are owner-side hardware checks.
