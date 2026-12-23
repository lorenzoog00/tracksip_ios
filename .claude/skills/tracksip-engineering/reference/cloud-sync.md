# Cloud sync

The phone is the source of truth while a night runs; Firestore (`users/<uid>/night_events`, `drink_entries`, `drink_types`, `challenges`, the profile) makes it reach the person's other devices and survive a new phone. Get this wrong and someone's BAC, or the time they may drive, is wrong. Read this before touching any of the files below, and add a test in `CrossDeviceSyncTests` or `CloudSyncTests` for every rule you change.

## The pieces

| Piece | File | Job |
|---|---|---|
| `CloudSyncService` | `Services/CloudSyncService.swift` | The protocol: pull, push and delete each kind of record. `FirebaseCloudSync` is the real one, `FakeCloudSync` (tests) records its `calls`. |
| `FirebaseManager` | `Firebase/FirebaseManager.swift` | The Firestore calls. `pushEvent`/`pushEntry` write with `setData(merge: true)`. |
| `CloudSync.push` | `State/CloudSync.swift` | **The one write queue** of the app. Writes run one at a time in the order they were made, retried, and "Sync failed" lights when one still fails. It captures the signed-in uid when a write is queued and drops the write if another account is signed in when it runs. Built once in `AppLifecycle`, shared by `NightOperations` and `CloudSync`. |
| `CloudLedger` | `Core/CloudLedger.swift` | What this phone knows about the account: which records it holds (`inCloud`), which have a write on its way (`pending`, numbered), and when each was last written (`touched`). Saved as `siptrack_cloud_ledger.json`, cleared at sign-out. |
| `NightOperations.send` | `State/NightOperations.swift` | Wraps every night/drink write: `beginCloudWrite` before, `finishCloudWrite` after it lands. |
| `NightStore.mergeCloudEvents` / `mergeCloudEntries` | `Features/Night/NightStore.swift` | Bring a pull's records in, by the rules below, through one shared `merge` function. |
| `CloudSync.apply` | `State/CloudSync.swift` | Runs the merges after a pull, removes nights deleted elsewhere, resends what needs it, merges the catalog and challenges. |
| `CloudSync.retrySync` | same | "Retry": pull, then `resend` every night, drink and unsent delete through the queue. |

## Rules

1. **Every write goes through the queue.** Never call `FirebaseManager.shared.push…` or `service.push…` outside `push { }`. Two queues, or a write beside the queue, reorder a delete and its undo.
2. **Send what is current, not a copy.** A resend reads the record when its turn comes (`resend(key)` → `sendCurrent`): if it is gone by then, the delete goes instead. Capturing a record when queuing it can bring back what was deleted or edited meanwhile.
3. **An emptied field is deleted in Firestore.** `setData(merge: true)` leaves out a field it is not given, so the old value would come back on the next pull. An optional that is now nil is written as `FieldValue.delete()` (`orDelete`). A new optional field gets the same treatment, and its name must be in `firestore.rules`' allowlist (don't edit rules from an app PR: ask the owner).
4. **A pull never overwrites what this phone changed.** A record with a write pending, or written after the pull started (`fence` = `CloudLedger.writeCount` when the pull began, `PulledData.writeFence`), keeps this phone's copy. The running night always keeps this phone's copy, and its drinks are only added to.
5. **Missing from the account means deleted elsewhere only when** the read came from the server (`allIds` is non-nil only then, never from cache), the ledger says the account had it, nothing here is busy with it, and the night has ended.
6. **A record never known to be uploaded** keeps this phone's copy and is sent (`needsSending`).
7. **Writes an earlier launch left unconfirmed** (app killed offline) are sent again after the first good server pull (`unconfirmedFromBefore`).
8. **Signed out, the ledger is untouched.** Writes "succeed" doing nothing; marking them uploaded would make the next sign-in think they were deleted.
9. **Incognito is sticky**: on in the account stays on here.
10. **A drink stores only its type's id.** Before a type's volume or ABV changes, or the type is deleted, the drinks logged with it get the dose as their own (`keepDose`), and a catalog pull keeps a local type that logged drinks still use (`mergeCloud(_:inUse:)`).
11. **Deleting a night deletes its drinks** in the same Firestore batch.
12. **Local files** are read record by record (`Lossy`): a record that does not decode is left out alone, the file is copied aside (`<key>.unreadable-<hash>.json`) and reported to Monitoring, and the copy's records come back by themselves once a later version reads them (`recoverUnreadable`).

## Before you change sync

- Write the scenario as a test first, with two moments in time: "phone A deletes while the pull runs", "the app is killed with a write pending, then opened". `CrossDeviceSyncTests` has helpers (`store()`, `uploaded`, `ended`, `drink(_:on:)`).
- Think about: offline, signed out, a second account, a second device, the running night, the app killed between two steps, a pull from cache.
- Never touch `functions/`, `firestore.rules`, `storage.rules` or `.github/` from an app PR.
