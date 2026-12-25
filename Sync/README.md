# OpenBoard sync preview

The Debug phone app is OpenBoard Dev. Release and `Mobile/build.sh ipa` use OpenBoard with a separate bundle identifier. Installing one does not migrate the other’s local store.

## Local verification

Run `./build.sh` then `Sync/check.sh` on Mac. Optionally pass a disposable database copy under /tmp. The check creates two temporary stores and an encrypted relay on a random loopback port. It verifies both transfer directions, unchanged revisions and conflict detection. The relay never receives the decryption key. The test removes its own temporary stores on exit.

## Proposed live rollout

1. Pair the Mac preview and OpenBoard Dev with a separate encrypted workspace seeded from a consistent copy of the Mac store. Keep ordinary Dev, desktop and SideStore databases separate.
2. Keep the encryption key in device keychains and pair each device through a one-time invitation. Authenticate the devices separately from encryption. Keep the hosted endpoint private to paired clients.
3. Send encrypted changes on save. Use WebSocket revision notifications while active and catch up on foreground or reconnect. Persist unsent edits locally. Store encrypted attachments separately by content digest to avoid retransmitting them with each change.
4. Verify simultaneous edits, deletion, offline recovery, attachment integrity and restoration from a backup before enabling sync on the original Mac store. Test the iPhone with the Mac asleep.
5. Pair the separate SideStore app only after reviewing the preview.

The current loopback test transfers a compressed full snapshot per changed revision and rejects concurrent changes. It does not merge them. No hosted transport, automatic sync or pairing is enabled in the apps yet.
