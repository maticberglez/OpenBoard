# Encrypted preview

Open **OpenBoard Sync Preview** on macOS and **OpenBoard Dev** on the phone. The original Mac app and the standalone release stay local. Preview data lives in a separate workspace identified by a random UUID. A preview is a copy taken at setup. It does not follow later edits in the original app.

## Using the preview

Open General settings → Sync to check the last connection, pause this session, sync now, resolve a conflict or restore a backup. Keep the phone app in the foreground and close any open editors to exchange changes. Automatic checks run about every three seconds while active, with longer retries after errors. Network failures leave edits in SQLite. A pause lasts until resume or restart.

The first upload is a compressed snapshot. Later revisions contain changed rows and positional references to unchanged rows. Edits to a note send that task and its changed history. Attachments are sent only on change. Each device still constructs a local snapshot to calculate the differences. The 24 MiB limit applies to a single encrypted revision. New devices replay the chain from the start. This preview has no server-side compaction or per-device revocation.

The client encrypts each revision with AES-GCM, binding it to its workspace and parent. The authenticated Worker stores encrypted revisions and accepts an append only against the current head. Concurrent writers refetch and merge against their last common snapshot. Independent fields merge automatically. If both sides changed a field, select a preferred side for collisions. If the combination would break references or validation, a separate confirmation is required to select an entire version. Both copies are backed up before resolution. Restoring replaces the preview across paired devices after the next sync. Each device keeps up to ten encrypted local recovery copies, independent of the original Mac app's backups. Recovery requires the workspace key.

## Verification and pairing

Run `./build.sh` then `Sync/check.sh` on Mac. Optionally supply a disposable SQLite copy in /tmp. The check creates isolated stores and a loopback service. It exercises incremental changes, offline edits, conflict resolution, restart, backup restoration and replay. No board fixtures are needed.

In `Sync/openboard-preview`, run `npm ci`, `npm run check`, `npm test -- --run` and `npx cf deploy --dry-run`. Verify the intended account with `npx cf auth whoami`. Supply TOKEN to deployment through a private secrets file outside the repository. The original /v1/board route remains isolated from /v2/board. Each protocol serves one workspace per deployment.

Use a mode 700 directory named /tmp/OpenBoard-Live-XXXXXXXX and a private mode 600 file called pair. It contains base64-encoded SyncProfile JSON with the HTTPS endpoint ending in /v2/board, a random URL-safe 32-byte bearer token, a separate random base64 AES-256 key and workspace UUID. Base64 does not protect secrets. Never put this file in Git or upload the key to the Worker. Keep recovery material in secure storage.

On an empty deployment, place a consistent disposable backup named mac.sqlite in the directory. Run `Sync/preview.sh verify "$directory"` after the loopback check. This seeds the workspace and compares a fresh download. Copy the closed seed database, its .revision and .backups into the dedicated workspace under Application Support/OpenBoard Preview/<workspace UUID> on the Mac before launch. Do not copy a live SQLite file without its journal.

Run `Sync/preview.sh mac "$directory"` once to create the separate app from the test build. With the signed Debug build installed and the phone unlocked, run `Sync/preview.sh phone "$directory" "$deviceName"`. These launches provision the device Keychains. Check pairing in Settings and reopen both apps without environment variables before retiring temporary credentials. Keep the same signing identity on updates. The release IPA contains no pairing credentials.
