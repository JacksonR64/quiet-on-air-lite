// Quiet On Air Lite: pause whatever is playing while any mic is in use, resume after.
// Only resumes what it paused itself. Build: ./install.sh
import Foundation
import CoreAudio
import AVFoundation

// Tune without rebuilding: defaults write com.jackson.quiet-on-air-lite.settings quietAfter 45
let settings = UserDefaults(suiteName: "com.jackson.quiet-on-air-lite.settings")!
let quietAfter = settings.object(forKey: "quietAfter") as? Double ?? 30      // seconds without speech before music plays during a Claude call
let speechLevel = settings.object(forKey: "speechLevel") as? Float ?? -42   // dB; louder than this counts as someone speaking
let resumeDelay = 1.0             // seconds of mic silence before resuming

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
    for _ in 0..<3 { if let r = askNowPlaying(cmd, ids) { return r } }
    return []
}
func askNowPlaying(_ cmd: String, _ ids: [String]) -> [String]? {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
    p.arguments = ["-e", loader, dylib]
    p.environment = ["QOA_CMD": cmd, "QOA_IDS": ids.joined(separator: "\n"), "HOME": NSHomeDirectory()]
    p.standardOutput = out
    do { try p.run() } catch { log("perl failed: \(error)"); return [] }
    DispatchQueue.global().asyncAfter(deadline: .now() + 8) { if p.isRunning { p.terminate() } }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    if p.terminationStatus != 0 { log("now playing helper exit \(p.terminationStatus)"); return nil }
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
}

func apps(_ ids: [String]) -> String {  // app names only: keep titles out of the log
    ids.map { String($0.prefix { $0 != "|" }) }.joined(separator: ", ")
}

func log(_ s: String) { print("\(Date()) \(s)"); fflush(stdout) }

if CommandLine.arguments.contains("--status") {
    let u = micUse(); print("pausing is", switchedOff ? "off" : "on"); print("mode:", mode.name); print("mic in use:", u.others || u.call != nil, "Claude call:", u.call != nil); nowPlaying("status").forEach { print($0) }; exit(0)
}
var switchedOff: Bool { settings.bool(forKey: "off") }
if let word = CommandLine.arguments.dropFirst().first, ["on", "off"].contains(word) {
    settings.set(word == "off", forKey: "off"); settings.synchronize()
    print("Quiet On Air Lite is \(word)"); exit(0)
}
var mode: Mode { Mode(rawValue: settings.string(forKey: "mode") ?? "") ?? .never }
if CommandLine.arguments.dropFirst().first == "mode" {
    let said = CommandLine.arguments.dropFirst(2).joined(separator: " ")
    if !said.isEmpty {
        guard let m = Mode(said: said) else { print("modes: \(Mode.allCases.map(\.name).joined(separator: ", "))"); exit(1) }
        settings.set(m.rawValue, forKey: "mode"); settings.synchronize()
    }
    print("mode: \(mode.name)"); exit(0)
}
if CommandLine.arguments.contains("--check") { checkCallRule(); exit(0) }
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

setvbuf(stdout, nil, _IOLBF, 0)
AVCaptureDevice.requestAccess(for: .audio) { log("microphone allowed: \($0)") }
if !settings.bool(forKey: "askedForSound") {  // have macOS ask now, not in the middle of the first call
    earQueue.async {
        let t = Tap(threshold: speechLevel)
        log("asked to hear Claude's voice: \(t.start(CATapDescription(stereoGlobalTapButExcludeProcesses: [])))")
        t.stop(); settings.set(true, forKey: "askedForSound")
    }
}

var paused: [String] = []  // ids we paused
var wasOn = false
var wasApart = false
var quietSince: Date? = nil
var ears: CallEars? = nil
var rule = CallRule()
var lastLook = Date()
var lastTalk = Date.distantPast  // in the way the mode cares about
var music: [String] = []  // what was last playing, to know where it comes out
log("Quiet On Air Lite running")
Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
    // Pause the moment a mic comes on, then find out who for: that second part is slow on a busy Mac.
    let use: MicUse
    if let e = ears, rule.paused || wasApart, e.live { use = MicUse(call: e.call) }
    else if ears == nil && !micOn() { use = MicUse() }
    else if !wasOn && ears == nil && !claudeApart() { use = MicUse(others: true) }
    else { use = micUse() }
    if let e = ears, use.call == nil || use.call! != e.call {
        log("call ended or moved, could hear both sides: \(e.works)")
        e.stop(); ears = nil
    }
    if let c = use.call, ears == nil { log("Claude call"); ears = CallEars(c, threshold: speechLevel); music = [] }
    let apart = use.call != nil && claudeApart() && inHeadphones(paused.isEmpty ? music : paused)
    if apart != wasApart { log(apart ? "music is only in the headphones, mode: \(mode.name)" : "music is not only in the headphones"); wasApart = apart }

    let last = [ears?.mic.lastSound, ears?.claude.lastSound].compactMap { $0 }.max()
    let ruleSays = rule.step(call: use.call != nil && !apart, works: ears?.works ?? false,
                            quietFor: last.map { Date().timeIntervalSince($0) } ?? 0,
                            claudeSpeaking: ears?.claude.lastSound.map { $0 > lastLook } ?? false, quietAfter: quietAfter)
    // Claude's words have short gaps, so Claude counts as talking for a moment after each sound.
    if apart, mode != .call, let e = ears, mode.pauses(mic: e.mic.lastSound.map { $0 > lastLook } ?? false,
                                        claude: e.claude.lastSound.map { Date().timeIntervalSince($0) < 0.8 } ?? false) { lastTalk = Date() }
    let forCall = mode == .call ? use.call != nil : apart ? Date().timeIntervalSince(lastTalk) < 4 : ruleSays
    lastLook = Date()
    let on = !switchedOff && (use.others || forCall)
    defer { wasOn = on }
    if on {
        quietSince = nil
        // Only as talking starts: anything started in the middle was started on purpose.
        if !wasOn && paused.isEmpty {
            if use.call != nil, !use.others, !apart, mode != .call, claudeApart() {
                music = nowPlaying("status").filter { $0.hasPrefix("playing ") }.map { String($0.dropFirst(8)) }
                if inHeadphones(music) { return }
            }
            let t = Date()
            paused = nowPlaying("pause")
            if !paused.isEmpty { music = paused }
            log((paused.isEmpty ? "talking, nothing playing" : "talking, paused \(apps(paused))") + String(format: " (%.1f s)", Date().timeIntervalSince(t)))
        }
    } else if !paused.isEmpty {
        let since = quietSince ?? Date()
        quietSince = since
        if Date().timeIntervalSince(since) >= resumeDelay {
            let back = nowPlaying("play", paused)
            log("quiet, resumed \(back.isEmpty ? "nothing, players now: \(nowPlaying("status").joined(separator: ", "))" : apps(back))")
            paused = []; quietSince = nil
        }
    }
}
RunLoop.main.run()
