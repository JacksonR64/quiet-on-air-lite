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

// macOS 15.4+ hides Now Playing from ordinary apps but not from Apple's own binaries,
// so perl loads our little nowplaying.dylib (nowplaying.m) and asks for us.
let dylib = Bundle.main.executableURL!.resolvingSymlinksInPath()
    .deletingLastPathComponent().appendingPathComponent("nowplaying.dylib").path
let loader = """
use DynaLoader; my $l = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
my $s = DynaLoader::dl_find_symbol($l, "qoa_run") or die "no symbol"; &{DynaLoader::dl_install_xsub("main::qoa", $s)};
"""

/// status: one line per player. pause: pauses all that are playing, returns their ids. play: resumes only `ids`.
func nowPlaying(_ cmd: String, _ ids: [String] = []) -> [String] {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
    p.arguments = ["-e", loader, dylib]
    p.environment = ["QOA_CMD": cmd, "QOA_IDS": ids.joined(separator: "\n"), "HOME": NSHomeDirectory()]
    p.standardOutput = out
    do { try p.run() } catch { log("perl failed: \(error)"); return [] }
    DispatchQueue.global().asyncAfter(deadline: .now() + 8) { if p.isRunning { p.terminate() } }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    if p.terminationStatus != 0 { log("now playing helper exit \(p.terminationStatus)") }
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
}

func apps(_ ids: [String]) -> String {  // app names only: keep titles out of the log
    ids.map { String($0.prefix { $0 != "|" }) }.joined(separator: ", ")
}

func log(_ s: String) { print("\(Date()) \(s)"); fflush(stdout) }

if CommandLine.arguments.contains("--status") {
    print("mic in use:", micInUse()); nowPlaying("status").forEach { print($0) }; exit(0)
}
if CommandLine.arguments.contains("--test") {  // pause what's playing, wait 3 s, resume it
    let ids = nowPlaying("pause")
    if ids.isEmpty { print("nothing playing"); exit(1) }
    sleep(3)
    let leftovers = nowPlaying("status").filter { $0.hasPrefix("playing") && !$0.contains("com.anthropic.") }
    let back = nowPlaying("play", ids)
    let ok = leftovers.isEmpty && back.sorted() == ids.sorted()
    print("paused:", apps(ids), "| still playing:", leftovers, "| resumed:", apps(back), ok ? "| OK" : "| FAILED")
    exit(ok ? 0 : 1)
}

var paused: [String] = []  // ids we paused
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
            log(paused.isEmpty ? "mic on, nothing playing" : "mic on, paused \(apps(paused))")
        }
    } else if !paused.isEmpty {
        let since = quietSince ?? Date()
        quietSince = since
        if Date().timeIntervalSince(since) >= resumeDelay {
            let back = nowPlaying("play", paused)
            log("mic off, resumed \(back.isEmpty ? "nothing" : apps(back))")
            paused = []; quietSince = nil
        }
    }
}
RunLoop.main.run()
