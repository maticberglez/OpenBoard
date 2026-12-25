# Encrypted sync

## Permanent workspace

The regular Mac app and newly started CLI and MCP clients use `~/Library/Application Support/OpenBoard/Live/OpenBoard.sqlite` when it exists. Otherwise they use the original local database. Restart existing MCP clients after migration. Keep the original file as a fallback. Only activate a verified, reconciled copy together with its matching encrypted `.revision` file. Explicit test stores stay separate.

The Mac uses the existing workspace credentials in Keychain. In **Settings → General → Pair iPhone**, show the QR code only in private. It contains the workspace key and access token. Closing the sheet hides the code but does not revoke a copy.

Build the standalone app with `Mobile/build.sh ipa`. Install `dist/OpenBoard.ipa` with SideStore. On first launch, tap **Scan QR code** and scan the Mac code inside OpenBoard. The first transfer only downloads revisions. Pairing is saved in the device Keychain after verification succeeds. Confirm the boards on both devices before removing any development build. Keep the same signing account and application identity for updates.

Permanent and development clients for the same workspace exchange real changes. The preview is no longer a sandbox once its workspace is promoted. Run experiments only on isolated copies.

## Updating to shared board views

Open the updated Mac app first, then update the existing iPhone app in place to build 3 or later. The Mac waits for the updated iPhone to send the first encrypted view revision. Older clients cannot read past that revision. Update them before using them again.

Sort, layout, hide completed, due date, priorities, task types, modules and labels travel per space. The selected lane, current space, navigation and notification settings stay local. On first exchange, existing nondefault Mac choices take precedence for the same field. Later, each device keeps its own pending changes to a field and takes remote changes to other fields. Clearing a filter counts as a change.

View revisions use the encrypted payload prefix `OpenBoard/views/1\n` followed by the JSON view map. They advance the same authenticated chain without applying a task import or rotating database backups. Ordinary task revisions retain the last view map. Only whitelisted board settings are included.

## Initial preview setup

Open **OpenBoard Sync Preview** on macOS and **OpenBoard Dev** on the phone. An initial preview is a copy taken at setup. Before promotion, it does not follow later edits in the original local app.

## Using the preview

Open General settings → Sync to check the last connection, pause this session, sync now, resolve a conflict or restore a backup. Keep the phone app in the foreground and close any open editors to exchange changes. Automatic checks run about every three seconds while active, with longer retries after errors. Network failures leave edits in SQLite. A pause lasts until resume or restart.

The first upload is a compressed snapshot. Later revisions contain changed rows and positional references to unchanged rows. Edits to a note send that task and its changed history. Attachments are sent only on change. Each device still constructs a local snapshot to calculate the differences. The 24 MiB limit applies to a single encrypted revision. New devices start at the latest compacted snapshot and replay subsequent changes. Clients older than mobile build 4 and its Mac counterpart may need updating to resume after compaction. There is no per-device revocation.

## Storage and automatic cleanup

Settings → General → Sync shows the Cloudflare SQLite database size for this workspace against the 1 GB free tier. The reported size includes database overhead and can include temporary staging space. Reusable pages may remain allocated after cleanup. This meter does not measure other workspaces or total account usage.

After 128 changes or 16 MiB of growth since the previous root, a fully caught-up client attempts compaction if the new snapshot would use fewer bytes. It encrypts the whole checkpoint including board views, verifies decryption locally, and compares each uploaded 1 MiB page against bytes read back from SQLite. A local recovery copy is saved before finalizing. Staging requires free space for a second encrypted copy. Keep headroom for the current board including attachments. Cleanup cannot shrink live attachments or visible task history.

A conditional transaction replaces the old transfer chain only while the same head and upload are current. A failed transfer leaves the prior chain readable. The next upload replaces any abandoned staging slot. Devices already at the current tag keep their checkpoint. An older client with pending edits downloads and authenticates the new root and merges using its own last common snapshot. Maintenance retries after five minutes on errors. If there is no space saving, it checks again after an hour.

The client encrypts each revision with AES-GCM, binding it to its workspace and parent. The authenticated Worker stores encrypted revisions and accepts an append only against the current head. Concurrent writers refetch and merge against their last common snapshot. Independent fields merge automatically. If both sides changed a field, select a preferred side for collisions. If the combination would break references or validation, a separate confirmation is required to select an entire version. Both copies are backed up before resolution. Restoring replaces the preview across paired devices after the next sync. Each device keeps up to ten encrypted local recovery copies, independent of the original Mac app's backups. Recovery requires the workspace key.

## Verification and pairing

Run `./build.sh` then `Sync/check.sh` on Mac. Optionally supply a disposable SQLite copy in /tmp. The check creates isolated stores and a loopback service. It exercises incremental changes, offline edits, conflict resolution, restart, backup restoration and replay. No board fixtures are needed. With Worker dependencies installed, run `Sync/check.sh --worker` to test multipart compaction, new pairing and offline edits against a temporary local Worker.

In `Sync/openboard-preview`, run `npm ci`, `npm run check`, `npm test -- --run` and `npx cf deploy --dry-run`. Verify the intended account with `npx cf auth whoami`. Supply TOKEN to deployment through a private secrets file outside the repository. The original /v1/board route remains isolated from /v2/board. Each protocol serves one workspace per deployment.

Use a mode 700 directory named /tmp/OpenBoard-Live-XXXXXXXX and a private mode 600 file called pair. It contains base64-encoded SyncProfile JSON with the HTTPS endpoint ending in /v2/board, a random URL-safe 32-byte bearer token, a separate random base64 AES-256 key and workspace UUID. Base64 does not protect secrets. Never put this file in Git or upload the key to the Worker. Keep recovery material in secure storage.

On an empty deployment, place a consistent disposable backup named mac.sqlite in the directory. Run `Sync/preview.sh verify "$directory"` after the loopback check. This seeds the workspace and compares a fresh download. Copy the closed seed database, its .revision and .backups into the dedicated workspace under Application Support/OpenBoard Preview/<workspace UUID> on the Mac before launch. Do not copy a live SQLite file without its journal.

Run `Sync/preview.sh mac "$directory"` once to create the separate app from the test build. With the signed Debug build installed and the phone unlocked, run `Sync/preview.sh phone "$directory" "$deviceName"`. These launches provision the device Keychains. Check pairing in Settings and reopen both apps without environment variables before retiring temporary credentials. Keep the same signing identity on updates. The release IPA contains no pairing credentials.
