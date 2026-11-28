// Quiet On Air Lite: pause Music/Spotify while any mic is in use, resume after.
// Only resumes apps it paused itself. Build: ./install.sh
import Foundation
import CoreAudio

let apps = ["Music", "Spotify"]   // AppleScript-controllable players (Music covers AirPlay to HomePod)
let resumeDelay = 1.0             // seconds of mic silence before resuming

// ponytail: MediaRemote "is playing" is blocked for 3rd-party apps on macOS 15.4+,
// so browsers aren't covered. Add per-app AppleScript here if needed.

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

@discardableResult
func script(_ src: String) -> String {
    var err: NSDictionary?
    return NSAppleScript(source: src)?.executeAndReturnError(&err).stringValue ?? ""
}

func pausePlaying() -> [String] {
    apps.filter { app in
        script("""
        if application "\(app)" is running then
            tell application "\(app)"
                if player state is playing then
                    pause
                    return "yes"
                end if
            end tell
        end if
        """) == "yes"
    }
}

func resume(_ paused: [String]) {
    for app in paused { script("tell application \"\(app)\" to play") }
}

func log(_ s: String) { print("\(Date()) \(s)"); fflush(stdout) }

if CommandLine.arguments.contains("--status") { print("mic in use:", micInUse()); exit(0) }

var paused: [String] = []
var quietSince: Date? = nil
log("Quiet On Air Lite running")
Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
    if micInUse() {
        quietSince = nil
        if paused.isEmpty {
            let p = pausePlaying()
            if !p.isEmpty { paused = p; log("mic on, paused \(p)") }
        }
    } else if !paused.isEmpty {
        let since = quietSince ?? Date()
        quietSince = since
        if Date().timeIntervalSince(since) >= resumeDelay {
            log("mic off, resuming \(paused)")
            resume(paused); paused = []; quietSince = nil
        }
    }
}
RunLoop.main.run()
