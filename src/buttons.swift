// Detect remote buttons and run what the user configured for them. See README.md.
//
// Normal remotes are read through IOHIDDevice, and hidutil silences the original key of every
// configured button. Some remotes send reports shorter than they declared, and macOS drops those
// before apps or hidutil can see them ("Input Report Errors" in IOReport). ButtonReader is the
// workaround for them; which one a remote needs is detected at run time.
import AppKit
import IOKit.hid

// MARK: Configuration

let configFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/tvremotemapper/config.json")

enum Action: Equatable {
    case none
    case key(code: Int, modifiers: [Int])
    case scroll(Int32) // 1 up, -1 down
    case run([String])
}

struct ConfigError: Error, CustomStringConvertible { let description: String }

private let keyCodes: [String: Int] = {
    var codes = ["right_command": 54, "right_option": 61, "right_control": 62, "right_shift": 60, "fn": 63,
                 "enter": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "home": 115, "end": 119,
                 "page_up": 116, "page_down": 121, "left": 123, "right": 124, "down": 125, "up": 126]
    // Positions on a US keyboard, indexed by key code.
    for (code, c) in "asdfhgzxcv bqweryt123465=97-80]ou[ip lj'k;\\,/nm.".enumerated() where c != " " { codes[String(c)] = code }
    codes["`"] = 50
    for (i, code) in [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90].enumerated() {
        codes["f\(i + 1)"] = code
    }
    return codes
}()
private let modifierCodes = ["cmd": 55, "shift": 56, "alt": 58, "ctrl": 59]
/// Flags as real hardware sends them, including the left- or right-hand-side bit.
private let modifierFlags: [Int: UInt64] = [
    55: 0x100008, 54: 0x100010, 56: 0x20002, 60: 0x20004, 58: 0x80020, 61: 0x80040, 59: 0x40001, 62: 0x42000,
    63: 0x800000,
]

/// {"vendor:product": {"button": "ctrl+tab" | "scroll_up" | "scroll_down" | "none" | ["/path/to/program", "argument"]}}
func parseConfig(_ data: Data) throws -> [String: [String: Action]] {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
        throw ConfigError(description: "expected an object of remotes, each an object of buttons")
    }
    return try root.mapValues { try $0.reduce(into: [:]) { result, entry in
        let (button, value) = entry
        guard button == "mic" || hidUsage(button) != nil else {
            throw ConfigError(description: "\"\(button)\": use mic, key:0x.. or consumer:0x..")
        }
        if let argv = value as? [String], !argv.isEmpty { return result[button] = .run(argv) }
        guard let text = value as? String else { throw ConfigError(description: "\(button): expected a key or a command list") }
        if text == "none" { return result[button] = Action.none }
        if text == "scroll_up" { return result[button] = .scroll(1) }
        if text == "scroll_down" { return result[button] = .scroll(-1) }
        let parts = text.split(separator: "+").map(String.init), modifiers = parts.dropLast().map { modifierCodes[$0] }
        guard let last = parts.last, let code = keyCodes[last], !modifiers.contains(nil) else {
            throw ConfigError(description: "\(button): unknown key \"\(text)\"")
        }
        result[button] = .key(code: code, modifiers: modifiers.compactMap { $0 })
    } }
}

/// "key:0x4f" or "consumer:0x41" as hidutil wants it: usage page in the high 32 bits.
private func hidUsage(_ button: String) -> Int? {
    let parts = button.split(separator: ":")
    guard parts.count == 2, parts[1].hasPrefix("0x"), let usage = Int(parts[1].dropFirst(2), radix: 16),
          let page = ["key": 7, "consumer": 0xC][String(parts[0])] else { return nil }
    return page << 32 | usage
}

/// Silence the original keys of configured buttons on one device; an empty list restores them.
func silenceArguments(vendor: Int, product: Int, buttons: [String]) -> [String] {
    let entries = buttons.compactMap(hidUsage).sorted()
        .map { "{\"HIDKeyboardModifierMappingSrc\":\($0),\"HIDKeyboardModifierMappingDst\":\(7 << 32)}" }
    return ["property", "--matching", "{\"VendorID\":\(vendor),\"ProductID\":\(product)}",
            "--set", "{\"UserKeyMapping\":[\(entries.joined(separator: ","))]}"]
}

/// The events a real keyboard sends: modifiers go down first and come up last.
func keyEvents(code: Int, modifiers: [Int], down: Bool) -> [(code: Int, down: Bool, flags: UInt64)] {
    var held: UInt64 = 0, events: [(code: Int, down: Bool, flags: UInt64)] = []
    for m in modifiers {
        let flag = modifierFlags[m] ?? 0
        events.append((m, down, down ? held | flag : held))
        held |= flag
    }
    if down { return events + [(code, true, held | (modifierFlags[code] ?? 0))] }
    return [(code, false, held)] + events.reversed()
}

// MARK: Reading buttons

/// nil when a read returned no report; 0 when all buttons are up.
func parseReport(_ b: [UInt8]) -> Int? {
    b.count >= 3 ? Int(b[1]) | Int(b[2]) << 8 : nil
}

/// Overlapping reads can deliver one report twice, and a release can be missed.
struct Presses {
    private var held = 0, at = 0.0
    /// A release with no press before it means a read missed the press.
    func isOrphanRelease(_ code: Int, at now: Double) -> Bool { code == 0 && held == 0 && now - at > 0.15 }
    mutating func isNew(_ code: Int, at now: Double) -> Bool {
        defer { if code == 0 || code != held || now - at > 0.15 { held = code; at = now } }
        return code != 0 && (code != held || now - at > 0.15)
    }
}

/// The keyboard side of a remote carries the same identifier as its Bluetooth peripheral.
private func hidDevice(_ id: UUID) -> IOHIDDevice? {
    let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    IOHIDManagerSetDeviceMatching(m, nil)
    return (IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice>)?
        .first { IOHIDDeviceGetProperty($0, "PhysicalDeviceUniqueID" as CFString) as? String == id.uuidString }
}

/// How many reports macOS has received from the device, including any it then dropped.
private func reportCount(_ d: IOHIDDevice) -> Int? {
    let state = IORegistryEntrySearchCFProperty(IOHIDDeviceGetService(d), kIOServicePlane, "DebugState" as CFString,
                                                nil, IOOptionBits(kIORegistryIterateRecursively)) as? [String: Any]
    return state?["ReportAvailableCalls"] as? Int
}

/// Reads buttons from a remote whose reports macOS drops. A pending GET_REPORT does get completed
/// with the raw bytes of the next notification, so keep reads outstanding. Some presses still slip by.
/// Reading costs radio time and so remote battery, so it stops when the remote goes unused.
/// While stopped, a local macOS counter reveals the next press but not which button it was.
// Limitation: 30 minutes trades battery for not losing the first press; the cost is unmeasured.
final class ButtonReader {
    private let lock = NSLock()
    private var activeUntil = Date.distantPast
    private let id: UUID, onReport: (Int) -> Void

    init(id: UUID, onReport: @escaping (Int) -> Void) {
        self.id = id
        self.onReport = onReport
        for _ in 0..<2 { Thread.detachNewThread { [unowned self] in run() } }
    }

    func wake() { lock.withLock { activeUntil = Date() + 30 * 60 } }

    private func run() {
        var device: IOHIDDevice?, reportID = CFIndex(0), count: Int?
        while true {
            autoreleasepool {
                if device == nil {
                    if let d = hidDevice(id), IOHIDDeviceOpen(d, 0) == kIOReturnSuccess {
                        // Limitation: handles buttons sent as one 16-bit consumer usage, as TV remotes do.
                        let consumer = IOHIDDeviceCopyMatchingElements(d, [kIOHIDElementUsagePageKey: 0xC] as CFDictionary, 0) as? [IOHIDElement]
                        reportID = consumer?.first { IOHIDElementGetType($0) != kIOHIDElementTypeCollection }.map { CFIndex(IOHIDElementGetReportID($0)) } ?? 0
                        device = d; count = nil
                        wake()
                    } else { usleep(1_000_000); return }
                }
                guard let d = device else { return }
                guard lock.withLock({ activeUntil > Date() }) else {
                    // Let the other thread's last read finish, or it looks like a button press.
                    if count == nil { usleep(1_000_000) }
                    let now = reportCount(d)
                    if let count, let now, now != count { log("remote active again"); wake() }
                    count = now
                    if now == nil { device = nil } // gone; look for it again
                    usleep(100_000)
                    return
                }
                count = nil
                var b = [UInt8](repeating: 0, count: 64), n = CFIndex(b.count)
                let r = IOHIDDeviceGetReport(d, kIOHIDReportTypeInput, reportID, &b, &n)
                guard r == kIOReturnSuccess else {
                    log("button read: 0x\(String(UInt32(bitPattern: r), radix: 16))")
                    IOHIDDeviceClose(d, 0); device = nil
                    usleep(1_000_000)
                    return
                }
                if let code = parseReport(Array(b[0..<n])) { DispatchQueue.main.async { self.onReport(code) } }
            }
        }
    }
}

/// Runs something once, then again and again until stopped, like a held keyboard key.
final class Repeater {
    private var timer: Timer?

    // Limitation: gives up after 100 repeats, in case the remote disconnects while a button is held.
    func start(delay: Double, interval: Double, limit: Int = 100, _ action: @escaping () -> Void) {
        stop()
        action()
        var count = 0
        timer = Timer(fire: Date() + delay, interval: interval, repeats: true) { [weak self] _ in
            count += 1
            count > limit ? self?.stop() : action()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }
    func stop() { timer?.invalidate(); timer = nil }
}

/// One remote's buttons.
final class RemoteButtons {
    let id: UUID, name: String, vendor: Int, product: Int, model: String
    /// Set by the owner; every button here loses its original key.
    var config: [String: Action] = [:] { didSet { if config != oldValue { silence() } } }
    /// The last argument says whether the button is being held, in which case onRelease follows.
    private let onPress: (RemoteButtons, String, Bool) -> Void, onRelease: () -> Void
    private var hid: IOHIDDevice?, waiting: IOHIDDevice?
    /// macOS drops this remote's reports, so its buttons have no original key and need ButtonReader.
    private var faulty: Bool
    private var reader: ButtonReader?, presses = Presses()
    private var heard = false, firstCount: Int?

    init(id: UUID, name: String, vendor: Int, product: Int, onPress: @escaping (RemoteButtons, String, Bool) -> Void,
         onRelease: @escaping () -> Void) {
        (self.id, self.name, self.vendor, self.product, self.onPress, self.onRelease) = (id, name, vendor, product, onPress, onRelease)
        model = String(format: "%04x:%04x", vendor, product)
        faulty = UserDefaults.standard.bool(forKey: "faulty-\(model)")
    }

    func connected(_ d: IOHIDDevice) { faulty ? read() : listen(d) }
    func wake() { reader?.wake() }
    func retry() { if let waiting { listen(waiting) } }

    private func read() {
        if reader == nil { reader = ButtonReader(id: id) { [weak self] in self?.report($0) } }
        wake()
    }

    private func report(_ code: Int) {
        let now = Date().timeIntervalSince(started)
        if presses.isOrphanRelease(code, at: now) { log("\(name): MISSED a button press") }
        guard presses.isNew(code, at: now) else { return }
        wake()
        // Releases get lost on these remotes, so a held button must not repeat: a tap could run away.
        onPress(self, "consumer:0x\(String(code, radix: 16))", false)
    }

    /// Listen to this device only, never to other keyboards.
    private func listen(_ d: IOHIDDevice) {
        // Without permission, leave the original keys alone; Buttons keeps retrying.
        waiting = IOHIDDeviceOpen(d, 0) == kIOReturnSuccess ? nil : d
        guard waiting == nil else { return }
        hid = d
        firstCount = nil
        silence()
        log("\(name): listening for buttons")
        IOHIDDeviceRegisterInputValueCallback(d, { ctx, _, _, value in
            let me = Unmanaged<RemoteButtons>.fromOpaque(ctx!).takeUnretainedValue()
            me.heard = true
            let e = IOHIDValueGetElement(value), usage = Int(IOHIDElementGetUsage(e))
            guard IOHIDValueGetLength(value) <= 8 else { return }
            if IOHIDValueGetIntegerValue(value) == 0 { return me.onRelease() }
            guard IOHIDValueGetIntegerValue(value) == 1 else { return }
            switch IOHIDElementGetUsagePage(e) {
            case 7 where (4...0xFF).contains(usage): me.onPress(me, "key:0x\(String(usage, radix: 16))", true)
            case 0xC where (1...0xFFFE).contains(usage): me.onPress(me, "consumer:0x\(String(usage, radix: 16))", true)
            default: break
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(d, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    /// Reports that arrive while none reach us mean macOS is dropping them.
    func checkForFault() {
        guard !faulty, !heard, let hid, let count = reportCount(hid) else { return }
        guard let firstCount else { return self.firstCount = count }
        guard count - firstCount >= 4 else { return } // about two presses
        log("\(name): macOS is dropping its button reports; reading them directly")
        IOHIDDeviceClose(hid, 0)
        self.hid = nil
        faulty = true
        UserDefaults.standard.set(true, forKey: "faulty-\(model)")
        read()
    }

    /// macOS forgets this whenever the remote reconnects, so it is repeated each time.
    func silence(restore: Bool = false) {
        guard !faulty, hid != nil else { return }
        let buttons = restore ? [] : config.keys.filter { $0 != "mic" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        p.arguments = silenceArguments(vendor: vendor, product: product, buttons: buttons)
        p.standardOutput = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); log("\(name): silenced \(buttons.count) original keys, status \(p.terminationStatus)") }
        catch { log("hidutil: \(error)") }
    }
}

// MARK: Acting on buttons

final class Buttons {
    private var remotes: [RemoteButtons] = []
    private var config: [String: [String: Action]] = [:]
    private var configDate: Date?
    private var held: Action?
    private let repeater = Repeater()
    private var busy = false
    private let queue = DispatchQueue(label: "actions", qos: .userInteractive) // serial: keeps presses in order

    init() {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        log("Input Monitoring (read buttons): \(IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted), "
            + "Accessibility (press keys): \(AXIsProcessTrusted())")
        loadConfig()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.loadConfig()
            self?.remotes.forEach { $0.retry(); $0.checkForFault() }
        }
    }

    /// Picks up edits while running. A broken file is reported and the last good one stays in use.
    private func loadConfig() {
        let date = (try? FileManager.default.attributesOfItem(atPath: configFile.path))?[.modificationDate] as? Date
        guard let date, date != configDate else { return }
        configDate = date
        do {
            config = try parseConfig(Data(contentsOf: configFile))
            log("config loaded: \(config.map { "\($0.key) (\($0.value.count) buttons)" }.sorted())")
            remotes.forEach { $0.config = config[$0.model] ?? [:] }
        } catch { log("CONFIG ERROR in \(configFile.path): \(error)") }
    }

    /// Called on every Bluetooth connection. The keyboard side can appear a little later.
    func connected(_ id: UUID, name: String, tries: Int = 10) {
        guard let d = hidDevice(id),
              let vendor = IOHIDDeviceGetProperty(d, kIOHIDVendorIDKey as CFString) as? Int,
              let product = IOHIDDeviceGetProperty(d, kIOHIDProductIDKey as CFString) as? Int else {
            if tries == 0 { return log("\(name): no buttons found") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.connected(id, name: name, tries: tries - 1) }
            return
        }
        let remote = remotes.first { $0.id == id } ?? {
            let new = RemoteButtons(id: id, name: name, vendor: vendor, product: product,
                                    onPress: { [weak self] in self?.pressed($1, on: $0, held: $2) },
                                    onRelease: { [weak self] in self?.repeater.stop() })
            new.config = config[new.model] ?? [:]
            log("\(name): model \(new.model)\(config[new.model] == nil ? ", not in the config" : "")")
            remotes.append(new)
            return new
        }()
        remote.connected(d)
    }

    private func pressed(_ button: String, on remote: RemoteButtons, held: Bool) {
        let action = remote.config[button]
        log("\(remote.name): button \(button)\(action == nil ? " (not configured)" : "")")
        repeater.stop()
        guard let action, action != .none else { return }
        busy = false // a new press always counts, even while the last action is running
        let act = { [weak self] in
            // Skip repeats that come faster than the action finishes, or they would go on after release.
            guard let self, !self.busy else { return }
            self.busy = true
            self.perform(action, down: true)
            self.perform(action, down: false)
            self.queue.async { DispatchQueue.main.async { self.busy = false } }
        }
        held ? repeater.start(delay: NSEvent.keyRepeatDelay, interval: 0.1, act) : act()
    }

    /// Held for as long as the remote streams, for push-to-talk dictation.
    func mic(_ on: Bool, from id: UUID) {
        let remote = remotes.first { $0.id == id }
        remote?.wake()
        if let action = held { perform(action, down: false); held = nil }
        guard on, let remote else { return }
        guard let action = remote.config["mic"] else { return log("\(remote.name): button mic (not configured)") }
        perform(action, down: true)
        held = action
    }

    private func checkCanPost() {
        if !AXIsProcessTrusted() { log("cannot press keys or scroll: Accessibility permission is missing") }
    }

    private func perform(_ action: Action, down: Bool) {
        switch action {
        case .none: break
        case .run(let argv):
            guard down else { return }
            queue.async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: NSString(string: argv[0]).expandingTildeInPath)
                p.arguments = Array(argv.dropFirst())
                p.standardOutput = FileHandle.nullDevice // errors still reach our log
                do { try p.run() } catch { return log("\(argv[0]): \(error)") }
                p.waitUntilExit()
                log("ran \(argv.joined(separator: " ")): status \(p.terminationStatus)")
            }
        case .scroll(let direction):
            guard down else { return }
            checkCanPost()
            // Like a real wheel, this scrolls whatever is under the mouse pointer.
            // Limitation: fixed distance per press; change the counts if it feels slow or fast.
            queue.async {
                for _ in 0..<3 {
                    let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: direction * 3, wheel2: 0, wheel3: 0)
                    e?.flags = [] // a held mic key must not turn this into Command-scroll
                    e?.post(tap: .cghidEventTap)
                    usleep(10_000)
                }
            }
        case .key(let code, let modifiers):
            if down { checkCanPost() }
            // Apps may check the live modifier state when they handle a key, so instant chords get lost.
            // Limitation: fixed timing; raise it if an app still misses shortcuts.
            queue.async {
                for event in keyEvents(code: code, modifiers: modifiers, down: down) {
                    if !event.down { usleep(event.code == code ? 40_000 : 10_000) }
                    let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(event.code), keyDown: event.down)
                    // Set flags explicitly so a held mic key does not turn Enter into Command-Enter.
                    e?.flags = CGEventFlags(rawValue: event.flags)
                    e?.post(tap: .cghidEventTap)
                    if event.down { usleep(10_000) }
                }
            }
        }
    }

    /// Before quitting: never leave the mic key stuck down or a remote silenced.
    func release() {
        repeater.stop()
        if let action = held { perform(action, down: false); held = nil }
        queue.sync {}
        remotes.forEach { $0.silence(restore: true) }
    }
}

func buttonsSelfTest(exampleConfig: Data?) {
    let parsed = try! parseConfig(Data(#"{"1:2": {"mic": "right_command", "key:0x4f": "ctrl+shift+tab", "consumer:0x41": ["/bin/echo", "x"], "key:0x3e": "none", "key:0x52": "scroll_up", "key:0x51": "scroll_down"}}"#.utf8))
    precondition(parsed["1:2"] == ["mic": .key(code: 54, modifiers: []), "key:0x4f": .key(code: 48, modifiers: [59, 56]),
                                   "consumer:0x41": .run(["/bin/echo", "x"]), "key:0x3e": Action.none,
                                   "key:0x52": .scroll(1), "key:0x51": .scroll(-1)])
    for bad in [#"{"1:2": {"mic": "hyper+x"}}"#, #"{"1:2": {"OK": "enter"}}"#, #"{"1:2": {"mic": []}}"#, "[]", "{"] {
        precondition((try? parseConfig(Data(bad.utf8))) == nil, bad)
    }
    if let exampleConfig { _ = try! parseConfig(exampleConfig) }
    precondition(["a": 0, "v": 9, "b": 11, "t": 17, "0": 29, "p": 35, "l": 37, ".": 47, "f13": 105].allSatisfy { keyCodes[$0.key] == $0.value })
    precondition(silenceArguments(vendor: 1, product: 2, buttons: ["key:0x3e"]).last ==
        #"{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":30064771134,"HIDKeyboardModifierMappingDst":30064771072}]}"#)
    precondition(silenceArguments(vendor: 1, product: 2, buttons: []).last == #"{"UserKeyMapping":[]}"#)
    precondition(keyEvents(code: 63, modifiers: [], down: true).map(\.flags) == [0x800000])
    let chord = keyEvents(code: 48, modifiers: [59, 56], down: true) + keyEvents(code: 48, modifiers: [59, 56], down: false)
    precondition(chord.map(\.code) == [59, 56, 48, 48, 56, 59], "\(chord)")
    precondition(chord.map(\.flags) == [0x40001, 0x60003, 0x60003, 0x60003, 0x40001, 0], "\(chord)")
    precondition(parseReport([2, 0x43, 0]) == 0x43 && parseReport([2, 0x24, 2]) == 0x224)
    precondition(parseReport([2]) == nil && parseReport([2, 0, 0]) == 0)
    var runs = 0
    let r = Repeater()
    r.start(delay: 0.1, interval: 0.02) { runs += 1 }
    precondition(runs == 1)
    RunLoop.main.run(until: Date() + 0.05)
    precondition(runs == 1, "a tap must act once")
    RunLoop.main.run(until: Date() + 0.2)
    precondition(runs > 3, "a held button must repeat")
    r.stop()
    let stopped = runs
    RunLoop.main.run(until: Date() + 0.1)
    precondition(runs == stopped, "releasing must stop it")
    r.start(delay: 0.01, interval: 0.01, limit: 3) { runs += 1 }
    RunLoop.main.run(until: Date() + 0.2)
    precondition(runs == stopped + 4, "a lost release must not repeat forever")
    var p = Presses()
    precondition(p.isOrphanRelease(0, at: 0.5) && !p.isOrphanRelease(0x43, at: 0.5))
    let got = [(0x43, 1.0), (0x43, 1.01), (0, 1.1), (0x43, 1.12), (0x43, 1.5), (0x44, 1.51)].map { p.isNew($0.0, at: $0.1) }
    precondition(got == [true, false, false, true, true, true], "\(got)")
}
