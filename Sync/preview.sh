#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
root=${2:?Pass a private preview directory}
[[ "$root" =~ ^/tmp/OpenBoard-Live-[a-zA-Z0-9]+$ && ! -L "$root" && -O "$root" ]] || exit 1
profile="$root/pair"
[[ -s "$profile" && -O "$profile" && ! -L "$profile" ]] || exit 1
case "$1" in
  mac)
    app="$HOME/Applications/OpenBoard Sync Preview.app"
    [[ ! -e "$app" ]] || { echo "Existing preview found. Open it from Applications."; exit 1; }
    ditto "$HOME/Applications/OpenBoard.app" "$app"
    plist="$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier org.openboard.syncpreview" "$plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName OpenBoard Sync Preview" "$plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName OpenBoard Sync Preview" "$plist"
    codesign --force --sign - "$app"
    export OPENBOARD_PREVIEW="$(cat "$profile")"
    exec "$app/Contents/MacOS/OpenBoard" ;;
  phone)
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    export DEVICECTL_CHILD_OPENBOARD_PREVIEW="$(cat "$profile")"
    exec xcrun devicectl device process launch --device "${3:?Supply the paired device name}" --terminate-existing com.maticberglez.openboard.dev ;;
  verify)
    [[ -f "$root/mac.sqlite" && ! -L "$root/mac.sqlite" && -O "$root/mac.sqlite" ]] || exit 1
    out=.build/sync
    xcrun swiftc -D SYNC_TEST -I "$out" Sources/OpenBoardCore/OpenBoardCore.swift Sources/OpenBoard/BoardSync.swift Sync/Verify.swift core/target/release/libopenboard_core.a -liconv -lsqlite3 -o "$out/verify"
    export OPENBOARD_PREVIEW="$(cat "$profile")"
    exec "$out/verify" "$root" ;;
  *) exit 2 ;;
esac
