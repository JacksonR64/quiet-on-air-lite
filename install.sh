#!/bin/sh
# Build and (re)start Quiet On Air Lite as a login item.
set -e
cd "$(dirname "$0")"
swiftc -O main.swift -o quiet-on-air-lite
clang -O2 -fobjc-arc -dynamiclib -arch arm64 -arch arm64e -arch x86_64 -framework Foundation nowplaying.m -o nowplaying.dylib
P=~/Library/LaunchAgents/com.jackson.quiet-on-air-lite.plist
cat > "$P" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.jackson.quiet-on-air-lite</string>
<key>ProgramArguments</key><array><string>$PWD/quiet-on-air-lite</string></array>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
<key>StandardOutPath</key><string>$HOME/Library/Logs/quiet-on-air-lite.log</string>
<key>StandardErrorPath</key><string>$HOME/Library/Logs/quiet-on-air-lite.log</string>
</dict></plist>
PL
launchctl bootout gui/$(id -u) "$P" 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "$P"
echo "Quiet On Air Lite is running. Log: ~/Library/Logs/quiet-on-air-lite.log"
