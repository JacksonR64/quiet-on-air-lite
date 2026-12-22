// Quiet On Air Lite: pause whatever is playing while any mic is in use, resume after.
// Only resumes what it paused itself. Build: ./install.sh
import Foundation
import CoreAudio

let resumeDelay = 1.0             // seconds of mic silence before resuming

func micInUse() -> Bool {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
    for id in ids {
        var s = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var n: UInt32 = 0
        AudioObjectGetPropertyDataSize(id, &s, 0, nil, &n)
        if n == 0 { continue }  // not an input device
        var r = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var running: UInt32 = 0
        var rs = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &r, 0, nil, &rs, &running)
        if running != 0 { return true }
    }
    return false
}

// macOS 15.4+ hides Now Playing from ordinary apps but not from Apple's own osascript, so ask through that.
// It sees what Control Centre sees: Music, Spotify, YouTube in a browser, etc.
// ponytail: one player only (the one Control Centre shows); if two play at once the other keeps going.
let nowPlayingJS = """
ObjC.import('Foundation');
function run(argv) {
  $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
  ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]);
  const R = $.NSClassFromString('MRNowPlayingRequest');
  const path = R.localNowPlayingPlayerPath, item = R.localNowPlayingItem;
  if (path.isNil() || item.isNil()) return '';
  const app = ObjC.unwrap(path.client.bundleIdentifier) || '';
  const title = ObjC.unwrap(item.nowPlayingInfo.valueForKey('kMRMediaRemoteNowPlayingInfoTitle')) || '';
  const id = app + '|' + title;
  if (argv[0] === 'pause') {
    if (!R.localIsPlaying || app.startsWith('com.anthropic.')) return '';  // never touch Claude's voice
    return $.MRMediaRemoteSendCommand(1, $()) ? id : '';
  }
  if (argv[0] === 'play') {  // only if it is still the thing we paused, and still paused
    if (R.localIsPlaying || id !== argv[1]) return '';
    return $.MRMediaRemoteSendCommand(0, $()) ? id : '';
  }
  return (R.localIsPlaying ? 'playing ' : 'paused ') + app;
}
"""

func nowPlaying(_ args: String...) -> String {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-l", "JavaScript", "-e", nowPlayingJS] + args
    p.standardOutput = out
    do { try p.run() } catch { log("osascript failed: \(error)"); return "" }
    DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if p.isRunning { p.terminate() } }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    if p.terminationStatus != 0 { log("osascript exit \(p.terminationStatus)") }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func appName(_ id: String) -> String { String(id.prefix { $0 != "|" }) }  // keep titles out of the log

func log(_ s: String) { print("\(Date()) \(s)"); fflush(stdout) }

if CommandLine.arguments.contains("--status") {
    print("mic in use:", micInUse()); print("now playing:", nowPlaying("status")); exit(0)
}
if CommandLine.arguments.contains("--test") {  // pause what's playing, wait 3 s, resume it
    let id = nowPlaying("pause")
    if id.isEmpty { print("nothing playing"); exit(1) }
    sleep(3)
    let mid = nowPlaying("status"), back = nowPlaying("play", id)
    sleep(1)
    let end = nowPlaying("status")
    print(mid, "->", end)
    exit(mid.hasPrefix("paused") && back == id && end.hasPrefix("playing") ? 0 : 1)
}

var paused = ""            // what we paused, "" = nothing
var micWasOn = false
var quietSince: Date? = nil
log("Quiet On Air Lite running")
Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
    let on = micInUse()
    defer { micWasOn = on }
    if on {
        quietSince = nil
        // Only as the mic goes live: anything started mid-call was started on purpose.
        if !micWasOn && paused.isEmpty {
            paused = nowPlaying("pause")
            log(paused.isEmpty ? "mic on, nothing playing" : "mic on, paused \(appName(paused))")
        }
    } else if !paused.isEmpty {
        let since = quietSince ?? Date()
        quietSince = since
        if Date().timeIntervalSince(since) >= resumeDelay {
            let back = nowPlaying("play", paused)
            log(back.isEmpty ? "mic off, left \(appName(paused)) alone" : "mic off, resumed \(appName(paused))")
            paused = ""; quietSince = nil
        }
    }
}
RunLoop.main.run()
