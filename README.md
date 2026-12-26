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
| Pauses | Everything macOS knows is playing: YouTube and other browser video, Apple Music, Spotify, podcasts |
| Resumes | 1 second after the mic stops, so short gaps don't make it flicker |
| Claude calls | On a Claude voice call, music also comes back after 30 seconds with nobody talking, and pauses again when Claude speaks |
| Headphones | If the music or video is only in Bluetooth headphones and Claude is on another output, a Claude call leaves it playing, or pauses it only while someone talks (see modes) |
| Polite | Only resumes what it paused. If nothing was playing, nothing starts. Never touches Claude's voice, and leaves alone anything you start mid-call |
| Footprint | Three small source files, no UI, no dependencies, runs at login |

## Install

Needs macOS 14.4 or later and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/JacksonR64/quiet-on-air-lite.git
cd quiet-on-air-lite
./install.sh
```

macOS asks for two permissions, Microphone and System Audio Recording. They are only used during Claude calls, to check how loud each side is. Nothing is recorded. Without them, music stays paused for the whole call.

To change the 30 seconds: `defaults write com.jackson.quiet-on-air-lite.settings quietAfter 45`, then run `./install.sh` again.

| Task | Command |
|---|---|
| Check whether any mic is live and what is playing | `./quiet-on-air-lite --status` |
| Pause what is playing for 3 s, then resume it | `./quiet-on-air-lite --test` |
| Turn pausing off or on (no restart) | `./quiet-on-air-lite off` / `./quiet-on-air-lite on` |
| Pause for the whole of a Claude call, headphones included | `./quiet-on-air-lite mode whole call` |
| Pause headphone audio on a call while either of you talks | `./quiet-on-air-lite mode anyone talking` |
| ...only while you talk | `./quiet-on-air-lite mode me talking` |
| ...only while Claude talks | `./quiet-on-air-lite mode claude talking` |
| ...never (the default until you pick one) | `./quiet-on-air-lite mode keep playing` |
| Watch the log | `tail -f ~/Library/Logs/quiet-on-air-lite.log` |
| Stop and remove from login | `launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.jackson.quiet-on-air-lite.plist` |
| Update after a code change | `./install.sh` |

## How it works

1. Every 0.3 s it asks Core Audio whether any input device is running (`kAudioDevicePropertyDeviceIsRunningSomewhere`). This is the same signal that turns on the orange mic dot in the menu bar.
2. When a mic goes live, it asks macOS for every player, through the private MediaRemote framework that Control Centre uses. Since macOS 15.4 ordinary apps can't read that but Apple's own binaries can, so the system `perl` loads a small helper (`nowplaying.m`) that asks. Each player that is playing gets a pause, and the tool remembers which. (The idea comes from [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter).)
3. When the mic has been quiet for a second, it sends play to just those, and only if the same thing is still there and still paused.

### Claude calls

The Claude app holds the mic for the whole call and doesn't say when it has gone into quiet listening, so the tool goes by loudness (`callears.swift`). It listens to the mic for you, and to the Claude app's own sound for Claude. While music plays the mic hears the music too, so what pauses it again is Claude speaking, not you.

## Limits

- **Must show up in Control Centre.** Sound from apps or pages that don't report what they're playing, or a muted video, isn't paused.
- **Private framework.** A macOS update could close this route. `./quiet-on-air-lite --test` shows whether it still works.
- **Music played straight on the HomePod** (from a phone, or by asking Siri) isn't controlled by the Mac, so it keeps playing.

## Background

This is the light version of [Quiet On Air](https://github.com/JacksonR64/quietonair), an earlier menu-bar app that paused HomePods and Apple TVs through Shortcuts and HomeKit. The Lite version drops the Shortcuts setup and controls the player on the Mac itself.

MIT licence.
