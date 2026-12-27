# POS PRO QA / release checklist

## Automated checks
- [ ] Flutter analyze passes on the release commit.
- [ ] Full Flutter test suite passes on the release commit.
- [ ] Android release APK builds and is uploaded from that exact commit.
- [x] Integer-paisa billing calculations, shift cash calculator and full checkout-to-payment/KOT/stock reconciliation have regression coverage.
- [x] Sync transport validates event identity, payload shape, batch duplicates and branch identity.
- [x] Sync repository integration tests cover order/bill apply, idempotent retry, conflict resolution and cross-branch rejection.
- [x] Backup integration tests cover valid restore, corrupt backup rejection and rollback after reopen failure.
- [x] Schema migration test covers upgrade from v1 through v5.
- [x] Security tests cover salted PIN hashes, wrong PIN and malformed stored hashes.

## Owner hardware checks
- [ ] Install and relaunch on Android phone.
- [ ] Install and relaunch on Android tablet.
- [ ] Print bill and KOT on 58mm and 80mm printers.
- [ ] Verify Bluetooth, USB and LAN/Wi-Fi printer connections.
- [ ] Pair two devices on the same Wi-Fi network.
- [ ] Pair two devices using phone hotspot.
- [ ] Create a backup on one device and restore it on another.

## Release gate
A checklist item marked complete above means code/test coverage has been added; it does not mean the current CI run has passed. Hardware checks remain intentionally owner-run.
