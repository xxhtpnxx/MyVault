#!/bin/bash
# Build CopyHTPN Bàn phím (.ipa chưa ký — ký lại bằng Sideloadly / eSign khi cài)
set -euo pipefail
cd "$(dirname "$0")"
VER=$(tr -d ' \n' < VERSION)
BUILD=${GITHUB_RUN_NUMBER:-1}
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
CC=(xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=15.0 -isysroot "$SDK" -fobjc-arc -fmodules -O2
    -Wno-deprecated-declarations -IShared -IKeyboard)

rm -rf build
APP=build/Payload/CopyHTPN.app
EXT=$APP/PlugIns/CopyKB.appex
mkdir -p "$EXT"

echo "== App"
"${CC[@]}" App/KBApp.m Shared/KBStore.m Shared/kbvn.c -o "$APP/CopyHTPN" \
    -framework UIKit -framework PhotosUI -framework ImageIO
echo "== Bàn phím"
"${CC[@]}" -fapplication-extension Keyboard/KBViewController.m Keyboard/KBKeysView.m Shared/KBStore.m Shared/kbvn.c \
    -o "$EXT/CopyKB" -framework UIKit -framework AudioToolbox -framework ImageIO \
    -Xlinker -e -Xlinker _NSExtensionMain -Xlinker -application_extension

sed -e "s/__VER__/$VER/" -e "s/__BUILD__/$BUILD/" Resources/App-Info.plist > "$APP/Info.plist"
sed -e "s/__VER__/$VER/" -e "s/__BUILD__/$BUILD/" Resources/KB-Info.plist > "$EXT/Info.plist"
plutil -lint "$APP/Info.plist" "$EXT/Info.plist"
plutil -convert binary1 "$APP/Info.plist"
plutil -convert binary1 "$EXT/Info.plist"
cp Resources/AppIcon*.png "$APP/"
printf 'APPL????' > "$APP/PkgInfo"

# ký giả (ldid) để nhúng entitlement App Group — Sideloadly / eSign đọc lại khi ký thật
ldid -SResources/kb.entitlements "$EXT/CopyKB"
ldid -SResources/app.entitlements "$APP/CopyHTPN"

cd build
zip -qry "CopyHTPN-KB_${VER}.ipa" Payload
ls -la "CopyHTPN-KB_${VER}.ipa"
