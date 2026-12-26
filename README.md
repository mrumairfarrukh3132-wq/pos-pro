# POS PRO

Offline-first restaurant point of sale for Android phones and tablets.

## Current delivery status

- Phase 13 — Multi-device and branches: **incomplete; end-to-end domain replication and device-pairing validation remain required.**
- Phase 14 — Premium UI: **in progress; automated analysis/tests passed on the current candidate, release APK build is still being verified.**
- Phase 15 — QA and release: **started; see [QA and release checklist](docs/QA_RELEASE_CHECKLIST.md).**

This repository is the source of truth. A phase is not considered complete until its implementation, automated checks, and required manual validation are recorded.

## Technology

- Flutter / Dart
- SQLite local database
- Riverpod state management
- GoRouter navigation
- ESC/POS printer integration
- GitHub Actions Android release builds

## Core principles

1. Offline-first: billing and kitchen workflows must work without internet.
2. Financial integrity: money is stored as integer minor units (paisa), never floating point.
3. Auditability: financial records are voided/reversed with reasons, not silently deleted.
4. Historical accuracy: order lines snapshot item names, prices, taxes and discounts.
5. Shift traceability: every cash movement is linked to a cash drawer and active shift.
6. Multi-device networking is an optional local-network layer; one-device mode works independently.

## Development

Install Flutter stable, then run:

```sh
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release
```

Database and architecture decisions are documented in `docs/`.
