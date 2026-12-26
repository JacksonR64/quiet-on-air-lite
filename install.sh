#!/bin/sh
# Build and (re)start Quiet On Air Lite as a login item.
# It is an app bundle so macOS can ask for the two permissions used during Claude calls.
# Signed with a fixed local certificate so a rebuild keeps them; without it, every rebuild asks again.
set -e
cd "$(dirname "$0")"
APP="$HOME/Applications/Quiet On Air Lite.app"
B="build/Quiet On Air Lite.app/Contents"
rm -rf build && mkdir -p "$B/MacOS"
swiftc -O main.swift callears.swift -o "$B/MacOS/quiet-on-air-lite"
clang -O2 -fobjc-arc -dynamiclib -arch arm64 -arch arm64e -arch x86_64 -framework Foundation nowplaying.m -o "$B/MacOS/nowplaying.dylib"
"$B/MacOS/quiet-on-air-lite" --check
cat > "$B/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.jackson.quiet-on-air-lite</string>
<key>CFBundleName</key><string>Quiet On Air Lite</string>
<key>CFBundleExecutable</key><string>quiet-on-air-lite</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>3.0</string>
<key>LSMinimumSystemVersion</key><string>14.4</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>To notice when you stop talking on a Claude call, so your music can come back. It only checks how loud it is and records nothing.</string>
<key>NSAudioCaptureUsageDescription</key><string>To notice when Claude speaks on a call, so your music can pause. It only checks how loud it is and records nothing.</string>
</dict></plist>
PL
codesign -f -s - "$B/MacOS/nowplaying.dylib"
codesign -f -s "Claude Ring Signing (local)" "build/Quiet On Air Lite.app" || codesign -f -s - "build/Quiet On Air Lite.app"
P=~/Library/LaunchAgents/com.jackson.quiet-on-air-lite.plist
launchctl bootout gui/$(id -u) "$P" 2>/dev/null || true
mkdir -p "$HOME/Applications"
rm -rf "$APP"
ditto "build/Quiet On Air Lite.app" "$APP"
ln -sf "$APP/Contents/MacOS/quiet-on-air-lite" quiet-on-air-lite
cat > "$P" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.jackson.quiet-on-air-lite</string>
<key>ProgramArguments</key><array><string>$APP/Contents/MacOS/quiet-on-air-lite</string></array>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
<key>StandardOutPath</key><string>$HOME/Library/Logs/quiet-on-air-lite.log</string>
<key>StandardErrorPath</key><string>$HOME/Library/Logs/quiet-on-air-lite.log</string>
</dict></plist>
PL
launchctl bootstrap gui/$(id -u) "$P"
echo "Quiet On Air Lite is running. Log: ~/Library/Logs/quiet-on-air-lite.log"
