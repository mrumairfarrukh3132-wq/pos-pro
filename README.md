# POS PRO

Offline-first universal restaurant point of sale for Android phones and tablets.

## Project status
**Phase 1 — Foundation:** in progress. This repository is the source of truth.

## Technology
- Flutter / Dart
- SQLite local database
- Riverpod state management
- GoRouter navigation
- ESC/POS thermal printer integration (later phase)
- GitHub Actions Android builds (later phase)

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
flutter run
```

Database and architecture decisions are documented in docs/.
