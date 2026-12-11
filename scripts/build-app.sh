#!/usr/bin/env bash
# Builds "Local LLM Switch.app" (Apple Silicon, ad-hoc signed) and a zip of it in dist/.
#   ./scripts/build-app.sh
#   VERSION=1.2.0 BUNDLE_ID=com.example.llmswitch ./scripts/build-app.sh
set -euo pipefail

[[ "$(uname -s)" == "Darwin" ]] || { echo "This builds a macOS app; run it on a Mac." >&2; exit 1; }
command -v swift >/dev/null || { echo "Swift not found. Install the Xcode command line tools: xcode-select --install" >&2; exit 1; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Local LLM Switch"
EXEC="LocalLLMSwitch"
VERSION="${VERSION:-$(cat "$ROOT/version.txt")}"
BUNDLE_ID="${BUNDLE_ID:-io.github.local-llm-switch}"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Building $EXEC $VERSION (release, arm64)"
cd "$ROOT/macos"
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

echo "==> Assembling $APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXEC" "$APP/Contents/MacOS/$EXEC"

swift "$ROOT/scripts/make-icon.swift" "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$EXEC</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSAppleEventsUsageDescription</key><string>Local LLM Switch quits the Ollama and OrbStack apps when you ask it to shut them down.</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Ad-hoc signing (no Apple Developer ID)"
codesign --force --sign - --timestamp=none "$APP"

ZIP="$DIST/LocalLLMSwitch-$VERSION.zip"
rm -f "$ZIP"
(cd "$DIST" && ditto -c -k --keepParent "$APP_NAME.app" "$(basename "$ZIP")")
echo "==> Done: $APP"
echo "         $ZIP"
