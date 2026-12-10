#!/bin/zsh
# Builds a universal build/CmdShift.app and build/CmdShift-<version>.zip. Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "${0:A:h}/.."
APP=build/CmdShift.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
[[ -f Resources/AppIcon.icns ]] || swift Scripts/make-icon.swift
for arch in arm64 x86_64; do
  swiftc -swift-version 6 -Osize ${=SWIFT_FLAGS:-} -target $arch-apple-macos14 -o build/CmdShift-$arch Sources/*.swift
done
lipo -create build/CmdShift-* -output "$APP/Contents/MacOS/CmdShift" && rm build/CmdShift-*
strip -x "$APP/Contents/MacOS/CmdShift"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Sign with the stable CmdShift identity when present, so macOS keeps permissions across
# updates and the in-app updater accepts the build. Falls back to ad-hoc signing.
SIGNING=~/.cmdshift-signing
KEYCHAIN=$SIGNING/signing.keychain-db
SIGN=(--sign -)
if [[ -f $KEYCHAIN ]]; then
  security unlock-keychain -p "$(<$SIGNING/keychain-password)" $KEYCHAIN
  trap 'security lock-keychain $KEYCHAIN' EXIT # never leave the signing key unlocked
  SIGN=(--sign "CmdShift Code Signing" --keychain $KEYCHAIN)
fi
codesign --force $SIGN --options runtime "$APP"
codesign --verify --strict "$APP"
VERSION=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
(cd build && ditto -c -k --keepParent CmdShift.app "CmdShift-$VERSION.zip")
echo "Built $APP ($(du -sh "$APP" | cut -f1)) and build/CmdShift-$VERSION.zip"
