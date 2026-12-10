#!/bin/bash
# Jaydash build script (Swift Package)
#   bash build.sh           build and launch
#   bash build.sh install   build, install to /Applications, and launch
set -euo pipefail
# When run from Jaydash's own terminal, the app is quit mid-build; keep going even if output is cut off
trap '' PIPE HUP
cd "$(dirname "$0")"

APP="Jaydash.app"
ARCH="$(uname -m)"

if ! command -v swift >/dev/null 2>&1; then
  echo "swift not found. Run this first:  xcode-select --install"
  exit 1
fi

if [[ ! -d .build/checkouts/SwiftTerm ]]; then
  echo "▶ First build: downloading SwiftTerm (1–2 min)…"
fi
echo "▶ Building ($ARCH)…"
swift build -c release --arch "$ARCH"
BIN_DIR="$(swift build -c release --arch "$ARCH" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Jaydash" "$APP/Contents/MacOS/Jaydash"
for bundle in "$BIN_DIR"/*.bundle; do
  if [[ -e "$bundle" ]]; then cp -R "$bundle" "$APP/Contents/Resources/"; fi
done
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key> <string>en</string>
  <key>CFBundleLocalizations</key>     <array><string>en</string><string>ko</string></array>
  <key>CFBundleName</key>              <string>Jaydash</string>
  <key>CFBundleDisplayName</key>       <string>Jaydash</string>
  <key>CFBundleIdentifier</key>        <string>io.github.cogito1016.jaydash</string>
  <key>CFBundleExecutable</key>        <string>Jaydash</string>
  <key>CFBundlePackageType</key>       <string>APPL</string>
  <key>CFBundleIconFile</key>          <string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>3.0</string>
  <key>CFBundleVersion</key>           <string>3</string>
  <key>LSMinimumSystemVersion</key>    <string>13.0</string>
  <key>LSUIElement</key>               <true/>
  <key>NSHighResolutionCapable</key>   <true/>
  <key>NSCalendarsUsageDescription</key>
  <string>Jaydash reads your calendars to show upcoming meetings in the panel's Schedule section.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>Jaydash reads your calendars to show upcoming meetings in the panel's Schedule section.</string>
</dict>
</plist>
PLIST

# Localized permission prompts (macOS picks one based on the system language)
mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/ko.lproj"
cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSCalendarsUsageDescription" = "Jaydash reads your calendars to show upcoming meetings in the panel's Schedule section.";
"NSCalendarsFullAccessUsageDescription" = "Jaydash reads your calendars to show upcoming meetings in the panel's Schedule section.";
STRINGS
cat > "$APP/Contents/Resources/ko.lproj/InfoPlist.strings" <<'STRINGS'
"NSCalendarsUsageDescription" = "패널의 '일정' 섹션에 다음 회의를 보여주기 위해 캘린더를 읽습니다.";
"NSCalendarsFullAccessUsageDescription" = "패널의 '일정' 섹션에 다음 회의를 보여주기 위해 캘린더를 읽습니다.";
STRINGS

if ! SIGN_ERR="$(codesign --force --deep --sign - --identifier io.github.cogito1016.jaydash "$APP" 2>&1)"; then
  echo "⚠️  Ad-hoc signing failed. The app will still be launched, but calendar access and similar features may not work."
  echo "    codesign: $SIGN_ERR"
fi

pkill -x Jaydash 2>/dev/null || true
sleep 0.3

if [[ "${1:-}" == "install" ]]; then
  rm -rf "/Applications/$APP"
  cp -R "$APP" /Applications/
  open "/Applications/$APP"
  echo "✅ Installed and launched /Applications/$APP"
else
  open "$APP"
  echo "✅ Build complete: $(pwd)/$APP (launched)"
fi
