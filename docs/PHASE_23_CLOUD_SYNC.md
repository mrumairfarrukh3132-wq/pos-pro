# POS PRO Phase 23 — Cloud sync, device approval and operational verification

## Implemented in source
- Firebase installation identity remains separate from local staff PIN/password login.
- A first device can claim the local business UUID as the cloud owner.
- Owner-issued pairing invitations use 256-bit random IDs and expire after 15 minutes.
- New installations submit a pairing request; the owner explicitly approves the device and role.
- Branch events are uploaded from the existing SQLite sync outbox and downloaded into the existing validated sync inbox.
- Automatic foreground sync retries every 45 seconds and when the app resumes; manual Sync Now remains available.
- Firestore events are immutable; retries are idempotent. Membership is branch-scoped.
- Firestore rules deny unauthenticated access, restrict event writes to approved branch members, and reserve membership/invitation management for the owner.
- Local Wi-Fi/hotspot sync remains available.
- Existing local database backup/restore and printer connection/test screens remain in place.

## Required Firebase deployment step
The repository contains `firebase.json` and a manual GitHub Actions workflow named **Deploy POS PRO Firestore Rules**. It requires a repository Actions secret named `FIREBASE_SERVICE_ACCOUNT_POS_PRO` containing a Firebase service-account JSON key with permission to deploy Firestore rules. After adding that secret, run the workflow manually from the `phase-23-cloud-sync-pairing-backup` branch. The rules are not live until this deployment succeeds.

The Firebase project must have Cloud Firestore created and Anonymous Authentication enabled. Do not use open Firestore rules.

## Multi-device setup
1. On the owner phone, create a local POS PRO database and use Backup & Restore to create a database backup.
2. Restore that same database backup on each additional POS PRO phone. This preserves the same business and branch UUIDs.
3. On the owner phone, open Branches & device sync and choose **Claim as cloud owner** once.
4. Choose **Invite device** and share the QR/code with the other phone. The invite expires after 15 minutes.
5. On the other phone, enter the code and submit a pairing request.
6. On the owner phone, choose **Approve requests**.
7. On both phones, choose **Sync cloud now** when internet is available. Local hotspot sync remains a separate option.

## Important operational limits
- Pairing currently requires the same local business/branch database IDs, so restore the owner database backup to each new phone before requesting approval.
- Cloud sync is event-based and uses the existing snapshot/inbox conflict validation. It retries while the app is in the foreground; it does not run as a guaranteed OS background task when the app is closed.
- Cloud sync currently transports the existing outbox event producers (checkout/sales, KOT status, and inventory mutations). It is not yet a full database replication layer: menu/catalog master-data edits, every settings table, and row deletions do not all have complete outbox coverage.
- Cloud sync does not synchronize staff PIN/password credentials.
- Anonymous Firebase identity is installation-scoped. Clearing app data or reinstalling can change that identity; the owner may need to approve the replacement installation.
- Cloud backup of the raw SQLite database is not implemented. The existing backup screen exports/restores a local `.db` file.
- The QR is displayed for sharing; the joining phone currently enters the code manually (QR scanning is not wired into the app).
- Physical printer, hotspot, and restore checks still require actual Android phones and compatible hardware. CI cannot certify those.

## Physical acceptance checklist
- Test bill and KOT on 58mm and 80mm Bluetooth printers.
- Test USB OTG printer on supported Android hardware.
- Test LAN/Wi-Fi printer by IP and port.
- Verify paper feed, cut, Urdu/long item names, duplicate prevention, and printer disconnect/reconnect.
- Connect two phones to one hotspot; push events in both directions, verify duplicate retries and conflict handling.
- Export a database backup, restore it to a second phone, open the app, verify business/branch/menu/orders, and retain a fresh rollback backup before destructive restore.
