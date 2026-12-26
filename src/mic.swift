// Virtual microphone without a driver: play PCM on our own muted output, tap it, and expose
// the tap as the input of a public aggregate device named TVRemoteMapper.
import AVFoundation
import CoreAudio

private let deviceUID = "io.github.quietcricket.tvremotemapper.microphone"

private func check(_ status: OSStatus, _ what: String) {
    log("\(what): \(status)")
    if status != noErr { cleanup(); exit(1) }
}

private func translate<Q>(_ sel: AudioObjectPropertySelector, _ qualifier: Q) -> AudioObjectID {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                       mElement: kAudioObjectPropertyElementMain)
    var q = qualifier, id = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let st = withUnsafeMutablePointer(to: &q) {
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<Q>.size), $0, &size, &id)
    }
    return st == noErr ? id : AudioObjectID(kAudioObjectUnknown)
}

/// Main-thread only. AVAudioEngine resamples, and plays silence whenever nothing is queued.
// Limitation: output runs for the app's whole life, which can stop the Mac idle-sleeping;
// start it on AUDIO_START if that matters.
final class VirtualMic {
    static let rate = 16000
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(VirtualMic.rate), channels: 1)!
    private var tap = AudioObjectID(kAudioObjectUnknown), aggregate = AudioObjectID(kAudioObjectUnknown)

    init() {
        // A crash can leave our public aggregate behind; remove it so only one ever exists.
        let stale = translate(kAudioHardwarePropertyTranslateUIDToDevice, deviceUID as CFString)
        if stale != kAudioObjectUnknown { check(AudioHardwareDestroyAggregateDevice(stale), "destroy stale aggregate") }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        start()
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            log("output configuration changed"); self?.start()
        }

        // The process object exists once we have an output stream.
        let process = translate(kAudioHardwarePropertyTranslatePIDToProcessObject, getpid())
        guard process != kAudioObjectUnknown else { log("no Core Audio process object"); exit(1) }
        let desc = CATapDescription(stereoMixdownOfProcesses: [process])
        desc.name = "TVRemoteMapper"
        desc.isPrivate = false
        desc.muteBehavior = .muted
        check(AudioHardwareCreateProcessTap(desc, &tap), "create tap")
        check(AudioHardwareCreateAggregateDevice([
            kAudioAggregateDeviceNameKey: "TVRemoteMapper",
            kAudioAggregateDeviceUIDKey: deviceUID,
            kAudioAggregateDeviceIsPrivateKey: false,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: desc.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ] as CFDictionary, &aggregate), "create aggregate")
    }

    private func start() {
        guard !engine.isRunning else { return }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        do { try engine.start(); player.play() } catch { log("engine start: \(error)") }
    }

    /// Drop anything queued and cushion against notification jitter (45 ms gaps were measured).
    func beginTake() {
        start()
        guard engine.isRunning else { return }
        player.stop(); player.play()
        play([Int16](repeating: 0, count: Self.rate * 80 / 1000), rate: Self.rate)
    }

    func play(_ pcm: [Int16], rate: Int) {
        start() // also recovers after sleep
        // Limitation: 8 kHz remotes get sample doubling; use AVAudioConverter if one sounds harsh.
        let copies = Self.rate / rate
        let count = pcm.count * copies
        guard engine.isRunning, count > 0,
              let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return }
        b.frameLength = b.frameCapacity
        for i in 0..<count { b.floatChannelData![0][i] = Float(pcm[i / copies]) / 32768 }
        player.scheduleBuffer(b)
    }

    func stop() {
        engine.stop()
        if aggregate != kAudioObjectUnknown { log("destroy aggregate: \(AudioHardwareDestroyAggregateDevice(aggregate))") }
        if tap != kAudioObjectUnknown { log("destroy tap: \(AudioHardwareDestroyProcessTap(tap))") }
    }
}

/// Test signal through the same path as speech: 440 Hz, one second on, one second off.
func playTone(into mic: VirtualMic) {
    let t0 = Date()
    var n = 0
    mic.beginTake()
    Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { _ in
        let due = Int(Date().timeIntervalSince(t0) * Double(VirtualMic.rate))
        mic.play((n..<max(n, due)).map { i in
            (i / VirtualMic.rate) % 2 == 0 ? Int16(1638 * sin(2 * .pi * 440 * Double(i) / Double(VirtualMic.rate))) : 0
        }, rate: VirtualMic.rate)
        n = max(n, due)
    }
    log("playing the test tone")
}
