// Finds voice remotes over Core Bluetooth and receives their speech. Never logs or saves audio,
// except in `record` mode.
// Command bytes and session rules follow ATVVoice (github.com/b0o/atvvoice), src/protocol and src/atvv.rs.
// Limitation: no Philips vendor handshake; port vendor_handshake from ATVVoice's src/ble.rs if testing one.
import CoreBluetooth

private func atvv(_ n: Int) -> CBUUID { CBUUID(string: "AB5E000\(n)-5A21-4F05-BC7D-AF01F617B664") }
private let service = atvv(1), txID = atvv(2), rxID = atvv(3), ctlID = atvv(4)

struct ADPCM {
    static let steps: [Int] = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66,
        73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449,
        494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272,
        2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493,
        10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767]
    var predictor = 0, index = 0
    mutating func decode(_ data: Data) -> [Int16] {
        data.flatMap { [$0 >> 4, $0 & 15] }.map { n in
            let step = Self.steps[index]
            var diff = step >> 3
            if n & 1 != 0 { diff += step >> 2 }
            if n & 2 != 0 { diff += step >> 1 }
            if n & 4 != 0 { diff += step }
            predictor = min(32767, max(-32768, predictor + (n & 8 != 0 ? -diff : diff)))
            index = min(88, max(0, index + [-1, -1, -1, -1, 2, 4, 6, 8][Int(n & 7)]))
            return Int16(predictor)
        }
    }
}

func adpcmSelfTest() {
    var d = ADPCM()
    // step 7: nibble 7 -> 0+7+3+1 = 11, index 8; step 16: nibble 8 -> -(16>>3) = 9, index 7
    precondition(d.decode(Data([0x78])) == [11, 9] && d.index == 7)
}

private func be16(_ d: Data, _ i: Int) -> Int { Int(d[i]) << 8 | Int(d[i + 1]) }
private func signed(_ v: Int) -> Int { Int(Int16(truncatingIfNeeded: v)) }

/// Finds voice remotes and keeps one session for each.
final class RemoteFinder: NSObject, CBCentralManagerDelegate {
    private var central: CBCentralManager!
    private var sessions: [UUID: VoiceRemote] = [:]
    private let recordings: URL?, mic: VirtualMic?
    private var raw: FileHandle?
    var onMic: (UUID, Bool) -> Void = { _, _ in }
    var onConnect: (UUID, String) -> Void = { _, _ in }

    init(mic: VirtualMic? = nil, recordings: URL? = nil) {
        self.mic = mic
        self.recordings = recordings
        if let dir = recordings {
            try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let rawURL = dir.appendingPathComponent("notifications-\(Int(Date().timeIntervalSince1970)).txt")
            FileManager.default.createFile(atPath: rawURL.path, contents: nil)
            raw = try! FileHandle(forWritingTo: rawURL)
        }
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
        // Remotes that macOS connects do not show up in scans, so keep checking the connected list.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.find() }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        log("bluetooth state \(c.state.rawValue) (5=on, 3=unauthorized), authorization \(CBCentralManager.authorization.rawValue)")
        if c.state != .poweredOn {
            // Power-off (including sleep) invalidates peripherals without a disconnect callback.
            sessions.values.forEach { $0.reset("bluetooth off") }
            sessions = [:]
        }
        find()
    }

    private func find() {
        guard central.state == .poweredOn else { return }
        central.retrieveConnectedPeripherals(withServices: [service]).forEach(attach)
        guard sessions.isEmpty else { return }
        // A HID remote can be connected without macOS having cached its ATVV service.
        central.retrieveConnectedPeripherals(withServices: [CBUUID(string: "1812"), CBUUID(string: "180F")])
            .filter { $0.name?.localizedCaseInsensitiveContains("remote") == true }.forEach(attach)
        if sessions.isEmpty, !central.isScanning {
            log("scanning; wake the remote by pressing a key")
            central.scanForPeripherals(withServices: nil)
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        let services = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        if services.contains(service) || p.name?.localizedCaseInsensitiveContains("remote") == true { attach(p) }
    }

    private func attach(_ p: CBPeripheral) {
        guard sessions[p.identifier] == nil else { return }
        central.stopScan()
        let session = VoiceRemote(p, mic: mic, recordings: recordings, raw: raw) { [weak self, id = p.identifier] in self?.onMic(id, $0) }
        sessions[p.identifier] = session
        session.log("connecting, id \(p.identifier)")
        central.connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        sessions[p.identifier]?.log("connected")
        onConnect(p.identifier, p.name ?? "Remote")
        p.discoverServices(nil)
    }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        sessions.removeValue(forKey: p.identifier)?.log("connect failed: \(String(describing: error))")
    }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        sessions[p.identifier]?.log("disconnected: \(error?.localizedDescription ?? "clean"); waiting to reconnect")
        sessions[p.identifier]?.reset("disconnect")
        c.connect(p) // pends until the remote wakes
    }

    func stop() {
        for s in sessions.values { s.stop(); central.cancelPeripheralConnection(s.peripheral) }
        try? raw?.close()
    }
}

/// The ATVV conversation with one remote.
final class VoiceRemote: NSObject, CBPeripheralDelegate {
    let peripheral: CBPeripheral
    private let mic: VirtualMic?, recordings: URL?, raw: FileHandle?, onMic: (Bool) -> Void
    private var tx: CBCharacteristic?
    private var subscribed = Set<CBUUID>()
    private var version = 0, codec = 1, streamID: UInt8 = 0
    private var active = false, decoder = ADPCM()
    private var pcm: [Int16] = [], sizes: [Int: Int] = [:]
    private var firstFrame = Date(), lastFrame = Date(), maxGap = 0.0, take = 0
    private var watchdog: Timer?

    init(_ p: CBPeripheral, mic: VirtualMic?, recordings: URL?, raw: FileHandle?, onMic: @escaping (Bool) -> Void) {
        peripheral = p
        self.mic = mic; self.recordings = recordings; self.raw = raw; self.onMic = onMic
        super.init()
        p.delegate = self
    }

    func log(_ s: String) { logLine("\(peripheral.name ?? "Remote"): \(s)") }

    func reset(_ why: String) {
        finish(why)
        tx = nil; subscribed = []; version = 0
    }

    func stop() {
        if active { closeMic(); finish("quit") }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == service }) else {
            return log("no ATVV voice service, only \(p.services?.map(\.uuid.uuidString) ?? []) \(error?.localizedDescription ?? "")")
        }
        p.discoverCharacteristics(nil, for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for ch in s.characteristics ?? [] {
            if ch.uuid == txID { tx = ch }
            if ch.uuid == rxID || ch.uuid == ctlID { p.setNotifyValue(true, for: ch) }
        }
        if let error { log("characteristic discovery: \(error)") }
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if let error { return log("cannot subscribe to \(ch.uuid): \(error)") }
        guard ch.isNotifying else { return p.setNotifyValue(true, for: ch) } // we only turn it off to renew it
        subscribed.insert(ch.uuid)
        if subscribed.isSuperset(of: [rxID, ctlID]) { getCaps() }
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {
        if let error { log("write failed: \(error)") }
    }

    /// When the app restarts quickly, the old process's exit can silently cancel our subscriptions,
    /// so if no answer comes, subscribe afresh; that ends up back here.
    private func getCaps() {
        guard version == 0, tx != nil, peripheral.state == .connected else { return }
        send([0x0A, 0x01, 0x00, 0x00, 0x03, 0x03], "GET_CAPS")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.version == 0, let s = self.peripheral.services?.first(where: { $0.uuid == service }) else { return }
            self.log("no answer; resubscribing")
            self.subscribed = []
            for ch in s.characteristics ?? [] where ch.uuid == rxID || ch.uuid == ctlID { self.peripheral.setNotifyValue(false, for: ch) }
        }
    }

    private func send(_ bytes: [UInt8], _ name: String) {
        guard peripheral.state == .connected, let tx else { return log("cannot send \(name)") }
        // Linux found remotes that ignore Write Commands unless the property is advertised.
        let type: CBCharacteristicWriteType = tx.properties.contains(.write) ? .withResponse : .withoutResponse
        log("-> \(name) \(hex(Data(bytes)))")
        peripheral.writeValue(Data(bytes), for: tx, type: type)
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        if let error { log("notification error: \(error)") }
        guard error == nil, let value = ch.value, !value.isEmpty else { return }
        let d = Data(value) // rebase indices to 0
        let isCTL = ch.uuid == ctlID
        raw?.write(Data("\(Date().timeIntervalSince(started)) \(isCTL ? "CTL" : "RX") \(hex(d))\n".utf8))
        isCTL ? control(d) : audio(d)
    }

    private func control(_ d: Data) {
        if d[0] != 0x0A { log("<- CTL \(hex(d))") }
        switch d[0] {
        case 0x0B where d.count >= 7:
            version = be16(d, 1)
            let codecs = version >= 0x100 ? d[3] : d[4]
            codec = codecs & 2 != 0 ? 2 : 1
            log("CAPS version 0x\(String(version, radix: 16)) codecs \(codecs) model \(version >= 0x100 ? Int(d[4]) : 0) frame size \(be16(d, 5))")
            log("voice ready")
        case 0x08:
            if active { closeMic(); finish("toggle") }
            else { send(version >= 0x100 ? [0x0C, 0x00] : [0x0C, 0x00, UInt8(codec)], "MIC_OPEN") }
        case 0x04:
            if active { finish("restart") }
            if d.count >= 4 { codec = Int(d[2]); streamID = d[3] }
            active = true
            mic?.beginTake()
            onMic(true)
            firstFrame = Date(); lastFrame = firstFrame
            watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self, self.active, Date().timeIntervalSince(self.lastFrame) > 5 else { return }
                self.closeMic(); self.finish("frame timeout")
            }
        case 0x0A where d.count >= 7:
            decoder.predictor = signed(be16(d, 4)); decoder.index = min(88, Int(d[6]))
        case 0x00:
            if active, !(d.count > 1 && d[1] == 2) { closeMic() }
            finish("AUDIO_STOP")
        default: break
        }
    }

    private func closeMic() { send(version >= 0x100 ? [0x0D, streamID] : [0x0D], "MIC_CLOSE") }

    private func audio(_ d: Data) {
        guard active else { return }
        let now = Date()
        if sizes.isEmpty { firstFrame = now } else { maxGap = max(maxGap, now.timeIntervalSince(lastFrame)) }
        lastFrame = now
        sizes[d.count, default: 0] += 1
        let start = pcm.count
        defer { mic?.play(Array(pcm[start...]), rate: codec == 2 ? 16000 : 8000) }
        if version >= 0x100 { pcm += decoder.decode(d) }
        else if d.count > 6 {
            decoder.predictor = signed(be16(d, 3)); decoder.index = min(88, Int(d[5]))
            pcm.append(Int16(decoder.predictor)); pcm += decoder.decode(d.dropFirst(6))
        }
    }

    private func finish(_ why: String) {
        watchdog?.invalidate(); watchdog = nil
        defer { active = false; pcm = []; sizes = [:]; maxGap = 0; decoder = ADPCM() }
        guard active else { return }
        onMic(false)
        let rate = codec == 2 ? 16000 : 8000
        let wall = lastFrame.timeIntervalSince(firstFrame)
        let peak = pcm.map { abs(Int($0)) }.max() ?? 0
        log(String(format: "take ended (%@): sizes %@, %.2fs wall, %.2fs audio at %d Hz, max gap %.0f ms, peak %d",
                   why, "\(sizes)", wall, Double(pcm.count) / Double(rate), rate, maxGap * 1000, peak))
        guard let dir = recordings, !pcm.isEmpty else { return }
        take += 1
        let url = dir.appendingPathComponent("take-\(Int(Date().timeIntervalSince1970))-\(take).wav")
        do { try wav(pcm, rate).write(to: url); log("wrote \(url.path)") } catch { log("WAV write failed: \(error)") }
    }
}

private func wav(_ pcm: [Int16], _ rate: Int) -> Data {
    var d = Data()
    func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    d += "RIFF".utf8; u32(36 + pcm.count * 2); d += "WAVEfmt ".utf8; u32(16); u16(1); u16(1)
    u32(rate); u32(rate * 2); u16(2); u16(16); d += "data".utf8; u32(pcm.count * 2)
    pcm.withUnsafeBytes { d.append(contentsOf: $0) }
    return d
}
