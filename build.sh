#!/bin/bash
# Builds Handset.app. Pass --install to copy it into /Applications and open it.
# UNIVERSAL=1 builds for Apple silicon and Intel together, as release.sh does.
#
# Signed with a local key kept in .signing, so Accessibility
# stays granted across rebuilds.
set -euo pipefail
cd "$(dirname "$0")"

SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk"
[ -d "$SDK" ] || SDK="$(xcrun --show-sdk-path)"
TARGET="$(uname -m)-apple-macosx13.0"

mkdir -p build assets .signing

KC="$PWD/.signing/handset.keychain-db"
if [ ! -f "$KC" ]; then
    cd .signing
    cat > cert.cnf <<'CNF'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=Handset Local Signing
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
    openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 7300 -config cert.cnf 2>/dev/null
    openssl pkcs12 -export -inkey key.pem -in cert.pem -out id.p12 -passout pass:handset -name "Handset Local Signing" \
        -macalg sha1 -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES
    security create-keychain -p handset "$KC"
    security set-keychain-settings "$KC"
    security unlock-keychain -p handset "$KC"
    security import id.p12 -k "$KC" -P handset -T /usr/bin/codesign -A >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k handset "$KC" >/dev/null 2>&1
    rm -f id.p12 key.pem cert.cnf
    cd ..
fi
security unlock-keychain -p handset "$KC"
IDENTITY="$(openssl x509 -in .signing/cert.pem -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)"

if [ ! -f assets/AppIcon.icns ]; then
    swiftc -O -sdk "$SDK" -target "$TARGET" tools/make_icon.swift -o build/make_icon
    build/make_icon assets/icon_1024.png
    ICONSET=build/AppIcon.iconset
    rm -rf "$PWD/build/AppIcon.iconset" && mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
        sips -z $s $s assets/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z $((s * 2)) $((s * 2)) assets/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o assets/AppIcon.icns
fi

if [ "${UNIVERSAL:-}" = 1 ]; then
    # Apple silicon and Intel in one app, for releases.
    for arch in arm64 x86_64; do
        swiftc -O -wmo -sdk "$SDK" -target "$arch-apple-macosx13.0" Sources/Handset/*.swift -o "build/Handset-$arch"
    done
    lipo -create build/Handset-arm64 build/Handset-x86_64 -output build/Handset
else
    swiftc -O -wmo -sdk "$SDK" -target "$TARGET" Sources/Handset/*.swift -o build/Handset
fi
VERSION="$(cat VERSION)"

APP="build/Handset.app"
rm -rf "$PWD/build/Handset.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/Handset "$APP/Contents/MacOS/Handset"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R web "$APP/Contents/Resources/web"
sips -z 180 180 assets/icon_1024.png --out "$APP/Contents/Resources/web/icon.png" >/dev/null

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Handset</string>
    <key>CFBundleDisplayName</key><string>Handset</string>
    <key>CFBundleIdentifier</key><string>local.handset.app</string>
    <key>CFBundleExecutable</key><string>Handset</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# codesign only finds the key while its keychain is on the search list, so add it for the signing and put the list back.
ORIG_KCS=()
while IFS= read -r line; do ORIG_KCS+=("$(echo "$line" | sed 's/^ *"//; s/"$//')"); done < <(security list-keychains -d user)
security list-keychains -d user -s "${ORIG_KCS[@]}" "$KC"
trap 'security list-keychains -d user -s "${ORIG_KCS[@]}"' EXIT
codesign --force --keychain "$KC" --sign "$IDENTITY" --identifier local.handset.app "$APP"
security list-keychains -d user -s "${ORIG_KCS[@]}"
echo "Built: $APP"

if [ "${1:-}" = "--install" ]; then
    pkill -x Handset 2>/dev/null || true
    sleep 0.4
    rm -rf /Applications/Handset.app
    cp -R "$APP" /Applications/Handset.app
    shift
    open /Applications/Handset.app --args "$@"
    echo "Installed: /Applications/Handset.app"
fi
