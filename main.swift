import Cocoa
import CoreBluetooth

final class Control: NSObject, NSApplicationDelegate, CBCentralManagerDelegate, CBPeripheralDelegate {
    let service = CBUUID(string: "BC87C043-A420-43E8-896D-40AB722F0321")
    let window = NSWindow(contentRect: NSMakeRect(0,0,460,340), styleMask: [.titled,.closable,.miniaturizable], backing: .buffered, defer: false)
    let status = NSTextField(labelWithString: "Starting Bluetooth…")
    let detail = NSTextField(labelWithString: "Open CodexLink on your Flipper Zero.")
    let button = NSButton()
    var radio: CBCentralManager!
    var device: CBPeripheral?
    var searching = false
    var seen = Set<UUID>()
    let serial = CBUUID(string: "8FE5B3D5-2E7F-4A98-2A48-7ACC60FE0000")
    var writer: CBCharacteristic?
    var ready = false
    var packets: [Data] = []
    var writing = false
    var remoteSent: UInt32 = 0
    var activeRemote: UInt32 = 0
    func localFile(_ name: String) -> URL? {
        guard CommandLine.arguments.count > 1 else { return nil }
        return URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name)
    }
    func invalidateRemote() {
        activeRemote = 0
        packets.removeAll()
        if let url = localFile("cancel") { try? Data().write(to: url, options: .atomic) }
    }
    func enqueue(_ data: Data) {
        packets.append(data); pump()
    }
    func pump() {
        guard !writing, !packets.isEmpty, let p = device, let w = writer, p.state == .connected else { return }
        writing = true
        p.writeValue(packets.removeFirst(), for: w, type: .withResponse)
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard p === device else { return }
        writing = false
        if error != nil { ready = false; invalidateRemote(); detail.stringValue = "Bluetooth write failed. Disconnect and reconnect." }
        else { pump() }
    }
    var heartbeat: Timer?
    let activity = NSTextField(labelWithString: "Starting Codex session…")
    let sessionHint = NSTextField(wrappingLabelWithString: "Prompts, replies, and request details appear in Terminal.")
    let stateNames = ["Idle", "Thinking", "Reading", "Editing", "Running a command", "Waiting for input", "Completed", "Failed", "Disconnected"]
    let stateKeys = ["idle", "thinking", "reading", "editing", "running", "waiting", "completed", "failed", "disconnected"]
    func updateSession() {
        var index = 8
        var elapsed = 0
        var remote: [String:Any]?
        if CommandLine.arguments.count > 1,
           let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("status.json")),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any],
           let updated = object["updated"] as? Double, Date().timeIntervalSince1970 - updated < 5 {
            index = stateKeys.firstIndex(of: object["state"] as? String ?? "") ?? 8
            elapsed = object["elapsed"] as? Int ?? 0
            remote = object["remote"] as? [String:Any]
        }
        activity.stringValue = "\(stateNames[index])  ·  \(elapsed / 60):\(String(format: "%02d", elapsed % 60))"
        sessionHint.stringValue = index == 5 ? "Codex needs your input. Review and answer the exact request in Terminal." : index == 8 ? "Session unavailable. Start ./codexlink from Terminal to reconnect." : "Session active in Terminal. Only status and summaries you publish are sent to Flipper."
        if ready, let p = device, p.state == .connected, packets.count < 2 {
            let seconds = min(65535, max(0, elapsed))
            // Fixed six-byte frame, comfortably below the minimum BLE ATT payload.
            let bytes: [UInt8] = [0x43, 1, UInt8(index), UInt8(seconds & 255), UInt8(seconds >> 8), 0]
            enqueue(Data(bytes))
            if let remote, let number = remote["id"] as? NSNumber, let body = remote["body"] as? String,
               let kind = remote["kind"] as? Int, let choices = remote["choices"] as? [String],
               let expires = remote["expires"] as? Double, expires > Date().timeIntervalSince1970 {
                let id = number.uint32Value
                if id != remoteSent {
                    remoteSent = id; activeRemote = id
                    let text = Array(body.utf8) + [0]
                    let total = (text.count + 9) / 10
                    for index in 0..<total {
                        var frame: [UInt8] = [0x44,1,UInt8(id & 255),UInt8((id >> 8) & 255),UInt8((id >> 16) & 255),UInt8(id >> 24),UInt8(index),UInt8(total),UInt8(kind*16+choices.count),UInt8(min(120,max(1,expires-Date().timeIntervalSince1970)))]
                        frame += Array(text.dropFirst(index*10).prefix(10))
                        while frame.count < 20 { frame.append(0) }
                        enqueue(Data(frame))
                    }
                }
            } else {
                activeRemote = 0
                enqueue(Data([0x45,1]))
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "CodexLink Control"
        window.isReleasedWhenClosed = false
        let label = NSTextField(labelWithString: "Flipper Zero")
        label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .systemOrange
        status.font = .systemFont(ofSize: 22, weight: .semibold)
        detail.textColor = .secondaryLabelColor
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(toggle)
        button.title = "Search again"
        button.isEnabled = false
        activity.font = .monospacedDigitSystemFont(ofSize: 20, weight: .medium)
        sessionHint.textColor = .secondaryLabelColor
        sessionHint.preferredMaxLayoutWidth = 390
        let separator = NSBox(); separator.boxType = .separator
        let stack = NSStackView(views: [label,status,detail,button,separator,activity,sessionHint])
        stack.orientation = .vertical
        stack.spacing = 15
        stack.frame = window.contentView!.bounds.insetBy(dx: 12, dy: 20)
        window.contentView!.addSubview(stack)
        window.center()
        window.makeKeyAndOrderFront(nil)
        radio = CBCentralManager(delegate: self, queue: .main)
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updateSession() }
        updateSession()
    }
    func applicationWillTerminate(_ notification: Notification) { invalidateRemote() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        ready = false
        writing = false
        invalidateRemote()
        device = nil
        searching = false
        button.isEnabled = central.state == .poweredOn
        if button.isEnabled { scan() }
        else {
            status.stringValue = central.state == .unauthorized ? "Bluetooth access denied" : "Bluetooth unavailable"
            detail.stringValue = "Enable Bluetooth and allow CodexLink in System Settings → Privacy & Security → Bluetooth."
        }
    }
    func scan() {
        ready = false
        writing = false
        invalidateRemote()
        writer = nil
        device = nil
        searching = true
        seen.removeAll()
        status.stringValue = "Finding your Flipper…"
        detail.stringValue = "Open CodexLink on your Flipper Zero."
        button.title = "Stop searching"
        radio.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.searching else { return }
            self.detail.stringValue = self.seen.isEmpty ? "No BLE signals received" : "Nearby BLE devices: \(self.seen.count) · No match"
        }
    }
    @objc func toggle() {
        if searching {
            radio.stopScan()
            searching = false
            status.stringValue = "Search paused"
            button.title = "Search again"
        } else if let d = device {
            if d.state == .disconnected {
                status.stringValue = "Connecting…"
                button.title = "Cancel"
                radio.connect(d)
            } else {
                ready = false
                invalidateRemote()
                device = nil
                radio.cancelPeripheralConnection(d)
                status.stringValue = "Disconnected"
                detail.stringValue = "Codex continues in Terminal."
                button.title = "Search again"
            }
        } else { scan() }
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String:Any], rssi RSSI: NSNumber) {
        guard searching else { return }
        let ids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        if seen.insert(p.identifier).inserted {
            detail.stringValue = "Nearby BLE devices: \(seen.count) · Scanning"
        }
        let label = (name ?? p.name ?? "").trimmingCharacters(in: .controlCharacters).uppercased()
        guard ids.contains(service) || ids.contains(CBUUID(string:"C0D3")) || ["CODEXLINK","CDXLINK"].contains(label) else { return }
        central.stopScan()
        searching = false
        device = p
        status.stringValue = "CodexLink signal found"
        detail.stringValue = String(p.identifier.uuidString.prefix(8)) + "  ·  " + RSSI.stringValue + " dBm"
        button.title = "Connect Flipper"
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard device === p else { return }
        p.delegate = self
        button.title = "Disconnect Flipper"
        status.stringValue = "Checking service…"
        p.discoverServices([serial])
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard device === peripheral else { return }
        guard error == nil, let s = peripheral.services?.first(where: {$0.uuid == serial}) else {
            radio.cancelPeripheralConnection(peripheral)
            return
        }
        writer = nil
        peripheral.discoverCharacteristics(nil, for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard p === device else { return }
        let chars = s.characteristics ?? []
        // Flipper serial RX and TX share the same suffix as flow control and RPC.
        let rxID = CBUUID(string: "19ED82AE-ED21-4C9D-4145-228E62FE0000")
        let txID = CBUUID(string: "19ED82AE-ED21-4C9D-4145-228E61FE0000")
        writer = chars.first { $0.uuid == rxID && !$0.properties.intersection([.write,.writeWithoutResponse]).isEmpty }
        guard writer != nil, let tx = chars.first(where: { $0.uuid == txID && !$0.properties.intersection([.notify,.indicate]).isEmpty }) else {
            status.stringValue = "Serial service mismatch"
            detail.stringValue = chars.map { String($0.uuid.uuidString.suffix(4)) + "/" + String($0.properties.rawValue) }.joined(separator:" ")
            return
        }
        p.setNotifyValue(true, for: tx)
    }
    func send(_ text: String, to p: CBPeripheral) {
        guard let w = writer, p === device else { return }
        guard w.properties.contains(.write) else { detail.stringValue = "Serial service must support acknowledged writes."; return }
        enqueue(Data(text.utf8))
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p === device else { return }
        guard error == nil, c.isNotifying else { status.stringValue = "Pairing failed"; detail.stringValue = "Confirm pairing on Flipper. Restart its CodexLink app, then search again."; return }
        status.stringValue = "Waiting for Flipper…"
        send("HELLO", to: p)
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === device, error == nil, let data = c.value else { return }
        let bytes = [UInt8](data)
        if ready && bytes.count == 6 && bytes[0] == 0x52 {
            let id = UInt32(bytes[1]) | UInt32(bytes[2]) << 8 | UInt32(bytes[3]) << 16 | UInt32(bytes[4]) << 24
            if id == activeRemote && id != 0, let url = localFile("reply.json"),
               let response = try? JSONSerialization.data(withJSONObject: ["id":id,"choice":UInt32(bytes[5])]) {
                activeRemote = 0
                try? response.write(to: url, options: .atomic)
            }
            return
        }
        switch String(decoding: data, as: UTF8.self) {
        case "READY": send("PING", to: p)
        case "PONG":
            status.stringValue = "Flipper connected"
            if !ready {
                invalidateRemote()
                if let url = localFile("status.json"), let data = try? Data(contentsOf: url),
                   let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any],
                   let remote = obj["remote"] as? [String:Any], let id = remote["id"] as? NSNumber { remoteSent = id.uint32Value }
            }
            ready = true
            detail.stringValue = "Connected · " + String(p.identifier.uuidString.prefix(8))
            updateSession()
        case "TEST":
            status.stringValue = "Flipper button received"
            send("PING", to: p)
        default: break
        }
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        if device === p { scan() }
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        ready = false
        invalidateRemote()
        if device === p && central.state == .poweredOn { scan() }
    }
}
let app = NSApplication.shared
let control = Control()
app.setActivationPolicy(.regular)
app.delegate = control
app.run()
