// During a Claude voice call: is anyone talking? Loudness only; no audio is kept, written or sent.
// Two ears: the mic (you), and a tap on the Claude app's own output (Claude, without the music in it).
import AppKit
import CoreAudio
import Foundation

func ids(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var a = AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(o, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
    var v = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr else { return [] }
    return Array(v.prefix(Int(n) / MemoryLayout<AudioObjectID>.size))
}
func value<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ fallback: T) -> T {
    var a = AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v = fallback, n = UInt32(MemoryLayout<T>.size)
    return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) } == noErr ? v : fallback
}

func inputs() -> [AudioObjectID] {
    ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        .filter { !ids($0, kAudioDevicePropertyStreams, kAudioDevicePropertyScopeInput).isEmpty }
}
/// Is any microphone on? Quick, but doesn't say who for, and we count too.
func micOn() -> Bool { inputs().contains { value($0, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) != 0 } }

struct MicUse { var call: (process: AudioObjectID, mic: AudioObjectID)?; var others = false }

/// Who has a real microphone open, leaving ourselves out. Asks about every app, so it takes seconds on a busy Mac. A Claude voice call is the Claude app holding it.
func micUse() -> MicUse {
    let mics = Set(inputs())
    var use = MicUse()
    for p in ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) {
        guard value(p, kAudioProcessPropertyIsRunningInput, UInt32(0)) != 0, value(p, kAudioProcessPropertyPID, pid_t(0)) != getpid(),
              let mic = ids(p, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput).first(where: mics.contains) else { continue }
        let app = value(p, kAudioProcessPropertyBundleID, "" as CFString) as String
        if app.hasPrefix("com.anthropic.claudefordesktop") { use.call = (p, mic) }
        else if app == "local.jacksonrhoden.claude-ring" && claudeApart() { continue }  // listens around calls; headphones don't get in its way
        else { use.others = true }
    }
    return use
}

/// Loudness of one input, in dB. Remembers when it was last above the threshold.
final class Ear {
    private let lock = NSLock(), threshold: Float
    private var proc: AudioDeviceIOProcID?, device = AudioObjectID(0), last: Date?, now: Float = -120
    init(threshold: Float) { self.threshold = threshold }
    var lastSound: Date? { lock.withLock { last } }
    var level: Float { lock.withLock { now } }
    func start(_ d: AudioObjectID) -> Bool {
        device = d
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, d, nil, { [weak self] _, input, _, _, _ in
            var sum: Float = 0, n = 0
            for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let s = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let c = Int(b.mDataByteSize) / 4
                for i in 0..<c { sum += s[i] * s[i] }
                n += c
            }
            guard let self, n > 0 else { return }
            let db = 10 * log10(max(sum / Float(n), 1e-12))
            self.lock.withLock { self.now = db; if db > self.threshold { self.last = Date() } }
        }) == noErr else { return false }
        return AudioDeviceStart(d, proc) == noErr
    }
    func stop() {
        guard let p = proc else { return }
        AudioDeviceStop(device, p); AudioDeviceDestroyIOProcID(device, p); proc = nil
    }
}

/// Opening an ear blocks until any permission prompt is answered, so never do it on the main thread.
let earQueue = DispatchQueue(label: "ears")

/// Hears what an app plays, and nothing else.
final class Tap {
    let ear: Ear
    private var tap = AudioObjectID(0), aggregate = AudioObjectID(0)
    init(threshold: Float) { ear = Ear(threshold: threshold) }
    func start(_ t: CATapDescription) -> Bool {
        t.isPrivate = true
        guard AudioHardwareCreateProcessTap(t, &tap) == noErr else { return false }
        let d: [String: Any] = [kAudioAggregateDeviceNameKey: "Quiet On Air Lite", kAudioAggregateDeviceUIDKey: UUID().uuidString,
                                kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
                                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: t.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]]
        guard AudioHardwareCreateAggregateDevice(d as CFDictionary, &aggregate) == noErr else { return false }
        return ear.start(aggregate)
    }
    func stop() {
        ear.stop()
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
    }
}

final class CallEars {
    let mic: Ear, voice: Tap, call: (process: AudioObjectID, mic: AudioObjectID)
    var claude: Ear { voice.ear }
    init(_ call: (process: AudioObjectID, mic: AudioObjectID), threshold: Float) {
        self.call = call; mic = Ear(threshold: threshold); voice = Tap(threshold: threshold)
        earQueue.async { [self] in
            let a = mic.start(call.mic), b = voice.start(CATapDescription(stereoMixdownOfProcesses: [call.process]))
            if !a || !b { log("can't listen to the call: mic \(a), Claude \(b)") }
        }
    }
    func stop() { earQueue.async { [self] in mic.stop(); voice.stop() } }
    /// Still the same call on the same mic? Two quick questions, unlike micUse().
    var live: Bool {
        value(call.process, kAudioProcessPropertyIsRunningInput, UInt32(0)) != 0
            && ids(call.process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput).contains(call.mic)
    }
    /// Without both permissions macOS hands us silence, which must not be mistaken for a quiet call.
    var works: Bool { mic.lastSound != nil && claude.lastSound != nil }
}

// Where each app's sound goes. Vorssaint can send one app to another output; everything else uses the Mac's.
func output(of app: String) -> AudioObjectID {
    let system = AudioObjectID(kAudioObjectSystemObject)
    let routes = UserDefaults(suiteName: "com.vorssaint.utils")?.dictionary(forKey: "appOutputDevices") as? [String: String] ?? [:]
    if let uid = routes.first(where: { app == $0.key || app.hasPrefix($0.key + ".") })?.value,  // a Chrome web app follows Chrome
       let d = ids(system, kAudioHardwarePropertyDevices).first(where: { value($0, kAudioDevicePropertyDeviceUID, "" as CFString) as String == uid }) { return d }
    return value(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
}
func bluetooth(_ d: AudioObjectID) -> Bool {
    [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(value(d, kAudioDevicePropertyTransportType, UInt32(0)))
}
// ponytail: any Bluetooth output counts as headphones; a Bluetooth speaker would too.
/// Headphones are connected and Claude isn't in them.
func claudeApart() -> Bool {
    ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        .contains { bluetooth($0) && !ids($0, kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput).isEmpty }
        && !bluetooth(output(of: "com.anthropic.claudefordesktop"))
}
/// Safari and apps built on WebKit (Friendly Streaming) all play under one name. The apps really making sound right now:
func webKitApps() -> [String] {
    typealias Owner = @convention(c) (pid_t) -> pid_t
    guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return [] }
    let owner = unsafeBitCast(f, to: Owner.self)
    return ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).filter {
        value($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0
            && (value($0, kAudioProcessPropertyBundleID, "" as CFString) as String).hasPrefix("com.apple.WebKit")
    }.compactMap { NSRunningApplication(processIdentifier: owner(value($0, kAudioProcessPropertyPID, pid_t(0))))?.bundleIdentifier }
}
func inHeadphones(_ players: [String]) -> Bool {
    !players.isEmpty && players.allSatisfy {
        let app = String($0.split(separator: "|").first ?? "")
        let apps = app.hasPrefix("com.apple.WebKit") ? webKitApps() : []
        return (apps.isEmpty ? [app] : apps).allSatisfy { bluetooth(output(of: $0)) }
    }
}

/// What pauses music during a Claude call. `call` is the whole call, wherever the music is.
/// The rest are for music that is only in headphones.
enum Mode: String, CaseIterable {
    case call, either, me, claude, never
    /// What to call it out loud. The short words above still work.
    var name: String {
        switch self {
        case .call: "whole call"
        case .either: "anyone talking"
        case .me: "me talking"
        case .claude: "Claude talking"
        case .never: "keep playing"
        }
    }
    init?(said: String) {
        if said.lowercased() == "jackson talking" { self = .me; return }
        guard let m = Mode.allCases.first(where: { [$0.rawValue, $0.name.lowercased()].contains(said.lowercased()) }) else { return nil }
        self = m
    }
    /// The mic can hear Claude through the speakers, so a sound there only counts as you while Claude is silent.
    func pauses(mic: Bool, claude: Bool) -> Bool {
        switch self {
        case .call: true
        case .either: mic || claude
        case .me: mic && !claude
        case .claude: claude
        case .never: false
        }
    }
}

/// Should the music be paused because of the call? Used when it isn't only in headphones. Paused from the start, plays once nobody has spoken for a
/// while, pauses again when Claude speaks. The mic can't be used for that last part: it hears the music too.
struct CallRule {
    var paused = false, inCall = false
    mutating func step(call: Bool, works: Bool, quietFor: Double, claudeSpeaking: Bool, quietAfter: Double) -> Bool {
        if !call { paused = false } else if !inCall { paused = true }
        else if paused { paused = !(works && quietFor >= quietAfter) }
        else { paused = claudeSpeaking }
        inCall = call
        return paused
    }
}
func checkCallRule() {
    let heard = [(true, false), (false, true), (true, true), (false, false)]  // you, Claude, both, nobody
    func m(_ x: Mode) -> [Bool] { heard.map { x.pauses(mic: $0.0, claude: $0.1) } }
    precondition(m(.either) == [true, true, true, false]); precondition(m(.me) == [true, false, false, false])
    precondition(Mode.allCases.allSatisfy { Mode(said: $0.name) == $0 && Mode(said: $0.rawValue) == $0 } && Mode(said: "Jackson talking") == .me && Mode(said: "loud") == nil)
    precondition(m(.claude) == [false, true, true, false]); precondition(m(.never) == [false, false, false, false])
    var r = CallRule()
    func s(_ call: Bool, _ quiet: Double, _ claude: Bool = false, works: Bool = true) -> Bool { r.step(call: call, works: works, quietFor: quiet, claudeSpeaking: claude, quietAfter: 30) }
    precondition(!s(false, 99)); precondition(s(true, 99)); precondition(s(true, 29)); precondition(s(true, 99, works: false))
    precondition(!s(true, 30)); precondition(!s(true, 1)); precondition(s(true, 0, true)); precondition(s(true, 5)); precondition(!s(true, 31)); precondition(!s(false, 0))
    print("call rule OK")
}
