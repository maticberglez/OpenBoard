#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
root=${2:?Pass the private preview directory}
[[ "$root" =~ ^/tmp/OpenBoard-Live-[a-zA-Z0-9]+$ && ! -L "$root" && -O "$root" ]] || exit 1
[[ -f "$root/mac.sqlite" && ! -L "$root/mac.sqlite" && -O "$root/mac.sqlite" ]] || exit 1
profile="$HOME/Library/Application Support/OpenBoard Preview/profile"
[[ -s "$profile" ]] || exit 1
case "$1" in
  mac)
    export APP_STORE="$root/mac.sqlite"
    export OPENBOARD_PREVIEW="$(cat "$profile")"
    exec "$HOME/Applications/OpenBoard.app/Contents/MacOS/OpenBoard" ;;
  phone)
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    export DEVICECTL_CHILD_OPENBOARD_PREVIEW="$(cat "$profile")"
    exec xcrun devicectl device process launch --device "${3:?Supply the paired device name}" --terminate-existing com.maticberglez.openboard.dev ;;
  verify)
    out=.build/sync
    xcrun swiftc -D SYNC_TEST -I "$out" Sources/OpenBoardCore/OpenBoardCore.swift Sources/OpenBoard/BoardSync.swift Sync/Verify.swift core/target/release/libopenboard_core.a -liconv -lsqlite3 -o "$out/verify"
    export OPENBOARD_PREVIEW="$(cat "$profile")"
    exec "$out/verify" "$root" ;;
  *) exit 2 ;;
esac
