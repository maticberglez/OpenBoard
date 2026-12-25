# OpenBoard sync preview

The Mac test build and OpenBoard Dev can share a disposable workspace. The ordinary Mac store, ordinary Dev store and separate OpenBoard SideStore release stay independent. A normal app launch uses local data. Preview edits never automatically migrate to the original boards.

## Local verification

Run `./build.sh` then `Sync/check.sh` on Mac. Optionally pass a disposable database copy under /tmp. The check creates two temporary stores and an encrypted relay on a random loopback port. It verifies both transfer directions, unchanged revisions and conflict detection. The relay never receives the decryption key.

Inside `Sync/openboard-preview`, run `npm ci`, `npm run check`, `npm test -- --run` and `npx cf deploy --dry-run`. Verify the intended account with `npx cf auth whoami`. The Worker needs one secret TOKEN, a random URL-safe 32-byte value, provided through a protected secrets file outside the repository. Never send the AES key to Cloudflare. Each deployment serves one workspace.

## Launching the paired preview

The launcher reads a private, mode 600 file at ~/Library/Application Support/OpenBoard Preview/profile. It contains base64-encoded SyncProfile JSON with the HTTPS endpoint ending in /v1/board, token, random base64 AES-256 key and workspace UUID. Keep it private. Base64 provides no security. This temporary pairing uses launch environment variables. Quit and launch normally to leave preview mode.

Use a mode 700 directory named /tmp/OpenBoard-Live-XXXXXXXX with a consistent disposable SQLite backup called mac.sqlite. Reuse that directory for the session. Never use the original database or a symlink. After running the local check, on an empty deployment run:

```sh
Sync/preview.sh verify "$directory"
Sync/preview.sh mac "$directory"
# In another terminal, with the signed Debug build installed and the iPhone unlocked
Sync/preview.sh phone "$directory" "$deviceName"
```

Wait for the preview indicator before editing. The Mac window and foreground phone check every three seconds, with longer retries offline. Phone polling pauses while a panel or drag is active. Each changed revision sends a compressed AES-GCM snapshot including attachments (24 MiB encrypted limit). Cloudflare holds the latest encrypted revision. Conflicting edits pause sync and keep both local copies. Preserve both before manual reconciliation. The temporary Mac directory may be cleared on restart.

Before daily use, add persistent Keychain pairing, independent device revocation, conflict resolution, separate encrypted attachments and recovery tests. The standalone IPA has no bundled credentials.
