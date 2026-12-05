import Cocoa
import CoreBluetooth

final class Control: NSObject, NSApplicationDelegate, CBCentralManagerDelegate, CBPeripheralDelegate {
    let service = CBUUID(string: "BC87C043-A420-43E8-896D-40AB722F0321")
    let window = NSWindow(contentRect: NSMakeRect(0,0,390,230), styleMask: [.titled,.closable,.miniaturizable], backing: .buffered, defer: false)
    let status = NSTextField(labelWithString: "Starting Bluetooth…")
    let detail = NSTextField(labelWithString: "Open CodexLink on your Flipper Zero.")
    let button = NSButton()
    var radio: CBCentralManager!
    var device: CBPeripheral?
    var searching = false
    var seen = Set<UUID>()
    let serial = CBUUID(string: "8FE5B3D5-2E7F-4A98-2A48-7ACC60FE0000")
    var writer: CBCharacteristic?

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "CodexLink Control · v3"
        window.isReleasedWhenClosed = false
        let label = NSTextField(labelWithString: "CODEXLINK   /   BLUETOOTH")
        label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .systemOrange
        status.font = .systemFont(ofSize: 22, weight: .semibold)
        detail.textColor = .secondaryLabelColor
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(toggle)
        button.title = "Search again"
        button.isEnabled = false
        let stack = NSStackView(views: [label,status,detail,button])
        stack.orientation = .vertical
        stack.spacing = 15
        stack.frame = window.contentView!.bounds.insetBy(dx: 12, dy: 20)
        window.contentView!.addSubview(stack)
        window.center()
        window.makeKeyAndOrderFront(nil)
        radio = CBCentralManager(delegate: self, queue: .main)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        device = nil
        searching = false
        button.isEnabled = central.state == .poweredOn
        if button.isEnabled { scan() }
        else {
            status.stringValue = central.state == .unauthorized ? "Bluetooth access denied" : "Bluetooth unavailable"
            detail.stringValue = "Check Bluetooth in System Settings."
        }
    }
    func scan() {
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
        p.writeValue(Data(text.utf8), for: w, type: w.properties.contains(.write) ? .withResponse : .withoutResponse)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p === device else { return }
        guard c.isNotifying else { status.stringValue = "Pairing failed"; return }
        status.stringValue = "Waiting for Flipper…"
        send("HELLO", to: p)
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === device, error == nil, let data = c.value else { return }
        switch String(decoding: data, as: UTF8.self) {
        case "READY": send("PING", to: p)
        case "PONG":
            status.stringValue = "Two-way test passed"
            detail.stringValue = "Press OK on Flipper to test again."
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
        if device === p && central.state == .poweredOn { scan() }
    }
}
let app = NSApplication.shared
let control = Control()
app.setActivationPolicy(.regular)
app.delegate = control
app.run()
