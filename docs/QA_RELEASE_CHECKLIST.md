# POS PRO QA / release checklist

## Automated checks
- [ ] Flutter analyze passes on the exact release commit.
- [ ] Full Flutter test suite passes on the exact release commit.
- [ ] Android release APK builds and is uploaded from that exact commit.
- [x] Integer-paisa billing calculations, shift cash calculator and full checkout-to-payment/KOT/stock reconciliation have regression coverage.
- [x] Sync transport validates event identity, payload shape, batch duplicates and branch identity.
- [x] Sync repository integration tests cover order/bill apply, idempotent retry, conflict resolution and cross-branch rejection.
- [x] Backup integration tests cover valid restore, corrupt backup rejection and rollback after reopen failure.
- [x] Schema migration regression test covers upgrade from v1 through latest schema v6, including bill/order link preservation.
- [x] Security tests cover salted PIN hashes, wrong PIN and malformed stored hashes.
- [x] Firestore security rules deployment completed successfully for project `pos-pro-c4c07`.

## Owner hardware checks
- [ ] Install and relaunch on Android phone.
- [ ] Install and relaunch on Android tablet.
- [ ] Print bill and KOT on 58mm and 80mm printers.
- [ ] Verify Bluetooth, USB and LAN/Wi-Fi printer connections.
- [ ] Pair two devices on the same Wi-Fi network.
- [ ] Pair two devices using phone hotspot.
- [ ] Create a backup on one device and restore it on another.

## Release gate
Automated checks must pass on the exact final commit before release. Passing CI does not certify physical printer, Android-device or real-network hardware behavior. Cloud sync is currently event-based with documented coverage limits; it is not a complete replication or cloud database-backup service.
