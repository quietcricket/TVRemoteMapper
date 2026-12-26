// Launch with run.sh. Modes:
//   (none)             microphone and buttons
//   tone               plays a test signal into the microphone, no remote needed
//   record DIRECTORY   saves speech as WAV files, plus the raw Bluetooth data, to debug a remote
//   self-test [CONFIG] runs the built-in checks, and checks a config file
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
let started = Date()
func logLine(_ s: String) { print(String(format: "%8.3f ", Date().timeIntervalSince(started)) + s) }
/// VoiceRemote has its own log, which adds the remote's name.
func log(_ s: String) { logLine(s) }
func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined(separator: " ") }

var cleanup: () -> Void = {}
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGTERM] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler { cleanup(); log("exit"); exit(0) }
    s.resume()
    signalSources.append(s)
}

let args = Array(CommandLine.arguments.dropFirst())
let os = ProcessInfo.processInfo.operatingSystemVersionString
log("pid \(getpid()), macOS \(os), args \(args)")
let app = NSApplication.shared // no UI, but macOS shows permission prompts more reliably for a real app
app.setActivationPolicy(.accessory)
var finder: RemoteFinder?
var mic: VirtualMic?
var buttons: Buttons?
switch args.first {
case "tone":
    cleanup = { mic?.stop() }
    mic = VirtualMic()
    playTone(into: mic!)
case nil:
    cleanup = { finder?.stop(); buttons?.release(); mic?.stop() }
    buttons = Buttons()
    mic = VirtualMic()
    finder = RemoteFinder(mic: mic)
    finder?.onMic = { id, on in buttons?.mic(on, from: id) }
    finder?.onConnect = { id, name in buttons?.connected(id, name: name) }
case "record" where args.count == 2:
    finder = RemoteFinder(recordings: URL(fileURLWithPath: args[1], isDirectory: true))
    cleanup = { finder?.stop() }
case "self-test":
    adpcmSelfTest()
    buttonsSelfTest(exampleConfig: args.count > 1 ? FileManager.default.contents(atPath: args[1])! : nil)
    log("ok"); exit(0)
default:
    log("usage: (no arguments) | tone | record DIRECTORY | self-test [CONFIG]"); exit(2)
}
app.run()
