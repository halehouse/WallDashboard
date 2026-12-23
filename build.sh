#!/bin/bash
# Builds "build/Wall Dashboard.app" with the Command Line Tools (no Xcode needed).
#   ./build.sh            universal app (Apple silicon + Intel)
#   ./build.sh install    build, then copy to /Applications and open it
#   ./build.sh dist       build, then make dist/Wall Dashboard.zip (app + Read Me First) for AirDrop
#   ./build.sh release "What's new"
#                         dist, then publish it on GitHub as release v<VERSION> (needs gh; bump VERSION first).
#                         Every installed copy sees it within a day under "Update Available" in the menu.
#                         The zip is signed with ~/.walldashboard-release-key (tools/release-sign.swift);
#                         the app only installs updates with a valid signature.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(cat VERSION)"
BUILD_NUM="$(date +%Y%m%d%H%M)"
NAME="Wall Dashboard"
APP="build/$NAME.app"
MIN_OS="13.0"
ARCHS=(arm64 x86_64)

rm -rf "$APP" build/obj
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

for arch in "${ARCHS[@]}"; do
  echo "Compiling for ${arch}..."
  swiftc -O -swift-version 5 -target "$arch-apple-macos$MIN_OS" -module-name WallDashboard \
    Sources/*.swift -o "build/obj/WallDashboard-$arch"
done
lipo -create "${ARCHS[@]/#/build/obj/WallDashboard-}" -output "$APP/Contents/MacOS/WallDashboard"

# Icon (drawn once by tools/make-icon.swift, then kept in Resources/)
if [[ ! -f Resources/AppIcon.icns ]]; then
  mkdir -p Resources
  rm -rf build/AppIcon.iconset
  swift tools/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -R web "$APP/Contents/Resources/web"
cp Resources/google-apps-script.js "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>local.walldashboard.app</string>
  <key>CFBundleExecutable</key><string>WallDashboard</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUM</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Fonts: M PLUS Rounded 1c and Manrope (SIL OFL). ical.js (MPL 2.0).</string>
</dict>
</plist>
PLIST

xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
echo "Built: $APP"

if [[ "${1:-}" == dist || "${1:-}" == release ]]; then
  rm -rf build/dist "dist/$NAME.zip"
  mkdir -p "build/dist/$NAME" dist
  ditto "$APP" "build/dist/$NAME/$NAME.app"
  cp "Read Me First.txt" "build/dist/$NAME/"
  xattr -cr "build/dist/$NAME"
  ditto -c -k --keepParent "build/dist/$NAME" "dist/$NAME.zip"
  echo "Made: dist/$NAME.zip ($(du -h "dist/$NAME.zip" | cut -f1))"
fi

if [[ "${1:-}" == install ]]; then
  pkill -x WallDashboard 2>/dev/null || true
  rm -rf "/Applications/$NAME.app"
  ditto "$APP" "/Applications/$NAME.app"
  open "/Applications/$NAME.app"
  echo "Installed to /Applications and opened."
fi

if [[ "${1:-}" == release ]]; then
  NOTES="${2:-}"
  [[ -n "$NOTES" ]] || { echo 'Usage: ./build.sh release "What changed (shown to people in the update alert)"'; exit 1; }
  if gh release view "v$VERSION" >/dev/null 2>&1; then
    echo "v$VERSION is already released. Change the number in the VERSION file first."; exit 1
  fi
  [[ -f ~/.walldashboard-release-key ]] || { echo "No release signing key (~/.walldashboard-release-key). See tools/release-sign.swift."; exit 1; }
  SIG="$(swift tools/release-sign.swift sign "dist/$NAME.zip")"
  PUB="$(sed -n 's/.*static let publicKey = "\(.*\)".*/\1/p' Sources/Updater.swift)"
  swift tools/release-sign.swift verify "dist/$NAME.zip" "$SIG" "$PUB" >/dev/null \
    || { echo "The signing key doesn't match the public key in Updater.swift; installed copies would refuse this update."; exit 1; }
  echo "$SIG" > "dist/$NAME.zip.sig"
  git add -A
  git diff --cached --quiet || git commit -q -m "Release $VERSION"
  git push -q
  gh release create "v$VERSION" "dist/$NAME.zip#$NAME.zip" "dist/$NAME.zip.sig#$NAME.zip.sig" --title "Wall Dashboard $VERSION" --notes "$NOTES"
  echo "Released v$VERSION."
fi
