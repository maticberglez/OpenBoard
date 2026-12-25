#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
mode=${1:-preview}
out="$PWD/.build/mobile/$mode"
case "$mode" in
  preview)
    sdk=macosx
    target="$(uname -m)-apple-macos15.0"
    app="$out/OpenBoard Preview.app/Contents/MacOS"
    library=core/target/release/libopenboard_core.a
    ;;
  ipa|device-core)
    if [[ -z ${DEVELOPER_DIR:-} && -d /Applications/Xcode.app/Contents/Developer ]]; then
      export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    fi
    unset SDKROOT PLATFORM_NAME IPHONEOS_DEPLOYMENT_TARGET
    if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
      echo "Install Xcode 26 or newer, open it and install iOS platform support, then run Mobile/build.sh ipa again." >&2
      exit 1
    fi
    sdk=iphoneos
    target=arm64-apple-ios18.0
    app="$out/Payload/OpenBoard.app"
    library=core/target/aarch64-apple-ios/release/libopenboard_core.a
    ;;
  *) echo "Usage: Mobile/build.sh [preview|ipa]" >&2; exit 2 ;;
esac
sdkpath=$(xcrun --sdk "$sdk" --show-sdk-path)
mkdir -p "$app"
(
  cd core
  cargo build --release --lib --quiet
  cargo run --release --quiet --bin uniffi-bindgen -- generate --library target/release/libopenboard_core.dylib --language swift --out-dir "$out"
  if [[ $mode != preview ]]; then
    IPHONEOS_DEPLOYMENT_TARGET=18.0 cargo build --release --lib --target aarch64-apple-ios
  fi
)
echo 'module OpenBoardCoreFFI { header "OpenBoardCoreFFI.h" export * }' > "$out/module.modulemap"
[[ $mode != device-core ]] || exit 0
xcrun --sdk "$sdk" swiftc -sdk "$sdkpath" -target "$target" -I "$out" \
  "$out/OpenBoardCore.swift" -D MOBILE Sources/OpenBoard/{MarkdownCommands,MarkdownFormatting,ViewState,Theme,SpaceTheme,Presentation,TaskParts,TaskTypeSettings,TaskSorting,BoardSync}.swift Mobile/*.swift \
  "$library" -liconv -lsqlite3 -o "$app/OpenBoard"
if [[ $mode == preview ]]; then
  sed "/MinimumOSVersion/d; /UIDeviceFamily/d; /UILaunchScreen/d; /LSRequiresIPhoneOS/d; s/mobile</preview</" Mobile/Info.plist > "$app/../Info.plist"
  mkdir -p "$app/../Resources"
  cp samples/sample-data.json "$app/../Resources/"
  codesign --force --sign - "$out/OpenBoard Preview.app"
  if [[ ${MOBILE_CHECK:-0} == 1 ]]; then
    "$app/OpenBoard"
    exit
  fi
  open -n "$out/OpenBoard Preview.app"
else
  cp Mobile/Info.plist "$app/"
  xcrun actool Mobile/Assets.xcassets --compile "$app" --platform iphoneos --target-device iphone \
    --minimum-deployment-target 18.0 --app-icon AppIcon --output-partial-info-plist "$out/icons.plist"
  /usr/libexec/PlistBuddy -c "Merge '$out/icons.plist'" "$app/Info.plist"
  codesign --force --sign - "$app"
  mkdir -p dist
  ditto -c -k --norsrc --noextattr --keepParent "$out/Payload" "$out/OpenBoard.ipa"
  mv "$out/OpenBoard.ipa" dist/OpenBoard.ipa
  echo "Ready for SideStore: $PWD/dist/OpenBoard.ipa"
fi
