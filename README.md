# Quiet On Air Lite

Pauses Music / Spotify while any Mac mic is in use (Handy, Hands Free, calls), resumes 1 s after the mic stops. Only resumes what it paused. Covers AirPlay to HomePod when Music on the Mac is the source.

- Install / update: `./install.sh` (builds, runs as a LaunchAgent at login)
- Check mic: `./quiet-on-air-lite --status`
- Log: `/tmp/quiet-on-air-lite.log`
- Stop: `launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.jackson.quiet-on-air-lite.plist`

Not covered: browsers / other players (macOS 15.4+ blocks reading "is playing" for those).
First pause may ask "quiet-on-air-lite wants to control Music": click OK.
