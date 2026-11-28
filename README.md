# Quiet On Air Lite

**Your music pauses while you speak and comes back when you stop.**

A tiny macOS background tool. When any microphone on your Mac goes live, for example during dictation, a voice assistant or a call, it pauses your music. When the mic goes quiet it picks the music up again.

## Why

I think out loud. I dictate most of what I write (with [Handy](https://handy.computer) and my own voice tools), and I do it best in silence.

- **Thinking needs quiet.** Even music the mic can't hear makes it harder to put a thought into words.
- **Loud music ruins dictation.** When the HomePod is booming, the speech-to-text picks up the lyrics and types them in with your sentence.
- **Muting isn't enough.** Handy can mute the Mac while it records, but that only silences the Mac's own speakers. Music sent from the Mac to a HomePod over AirPlay keeps playing. Pausing the player stops the music wherever it is playing.

## What it does

| | |
|---|---|
| Trigger | Any Mac microphone in use (dictation, voice assistants, calls) |
| Pauses | Apple Music and Spotify, including Music playing to a HomePod or AirPlay speaker |
| Resumes | 1 second after the mic stops, so short gaps don't make it flicker |
| Polite | Only resumes what it paused. If nothing was playing, nothing starts |
| Footprint | One ~80-line Swift file, no UI, no dependencies, runs at login |

## Install

Needs macOS and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/JacksonR64/quiet-on-air-lite.git
cd quiet-on-air-lite
./install.sh
```

The first time it pauses music, macOS asks whether `quiet-on-air-lite` may control Music (or Spotify). Click **OK**.

| Task | Command |
|---|---|
| Check whether any mic is live | `./quiet-on-air-lite --status` |
| Watch the log | `tail -f /tmp/quiet-on-air-lite.log` |
| Stop and remove from login | `launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.jackson.quiet-on-air-lite.plist` |
| Update after a code change | `./install.sh` |

## How it works

1. Every 0.3 s it asks Core Audio whether any input device is running (`kAudioDevicePropertyDeviceIsRunningSomewhere`). This is the same signal that turns on the orange mic dot in the menu bar.
2. When a mic goes live, it asks Music and Spotify over AppleScript whether they are playing, pauses the ones that are, and remembers which ones it paused.
3. When the mic has been quiet for a second, it presses play on just those apps.

## Limits

- **Only Music and Spotify.** Since macOS 15.4, apps can't read the system "now playing" state, so the tool can't safely tell whether browser tabs or other players are playing. Any app with an AppleScript `player state` can be added to the `apps` list in `main.swift`.
- **Music played straight on the HomePod** (from a phone, or by asking Siri) isn't controlled by the Mac, so it keeps playing.

## Background

This is the light version of [Quiet On Air](https://github.com/JacksonR64/quietonair), an earlier menu-bar app that paused HomePods and Apple TVs through Shortcuts and HomeKit. The Lite version drops the Shortcuts setup and controls the player on the Mac itself.

MIT licence.
