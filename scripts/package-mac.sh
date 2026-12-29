#!/usr/bin/env bash
# Builds target/BloodTrails.app.
#
#   scripts/package-mac.sh              build and sign
#   scripts/package-mac.sh --install    also copy it to /Applications
#   scripts/package-mac.sh --zip        also pack it for a release, with its checksum
#
# SIGN_ID   Name of a code signing identity in your keychain. Without one the app is signed ad hoc,
#           and macOS forgets its Accessibility permission each time it is rebuilt.
# VERSION   Defaults to 0.2.0.
set -euo pipefail
cd "$(dirname "$0")/.."

install=0
zip=0
for arg in "$@"; do
  case "$arg" in
    --install) install=1 ;;
    --zip) zip=1 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

blood="$(command -v blood || echo "$HOME/.blood/bin/blood")"
version="${VERSION:-0.2.0}"
app="target/BloodTrails.app"

"$blood" build trails.main -o target/trails

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp target/trails "$app/Contents/MacOS/BloodTrails"

icons="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$icons"
trap 'rm -rf "$(dirname "$icons")"' EXIT
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" assets/AppIcon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" assets/AppIcon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
cp -R assets/art assets/fonts "$app/Contents/Resources/"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>BloodTrails</string>
  <key>CFBundleDisplayName</key><string>BloodTrails</string>
  <key>CFBundleIdentifier</key><string>app.bloodtrails</string>
  <key>CFBundleExecutable</key><string>BloodTrails</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"

if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --sign "$SIGN_ID" "$app"
else
  codesign --force --sign - "$app"
  echo "Signed ad hoc: macOS will ask for Accessibility again after each rebuild. See README.md to avoid that." >&2
fi
codesign --verify --deep --strict "$app"
echo "Built $app"

if [ "$zip" -eq 1 ]; then
  name="BloodTrails-$version-arm64.zip"
  rm -f "target/$name" "target/$name.sha256"
  # Unlike zip, ditto keeps what the signature covers.
  ditto -c -k --keepParent "$app" "target/$name"
  (cd target && shasum -a 256 "$name" > "$name.sha256")
  echo "Packed target/$name"
fi

if [ "$install" -eq 1 ]; then
  rm -rf /Applications/BloodTrails.app
  cp -R "$app" /Applications/
  # An ad hoc signature is new each time, and the old permission would sit in the list doing nothing.
  if [ -z "${SIGN_ID:-}" ]; then tccutil reset Accessibility app.bloodtrails >/dev/null || true; fi
  echo "Installed /Applications/BloodTrails.app"
fi
