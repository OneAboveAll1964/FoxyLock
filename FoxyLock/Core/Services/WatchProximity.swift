import Combine
import CoreBluetooth
import Foundation

/// A Bluetooth device seen nearby that may be your Apple Watch.
nonisolated struct NearbyDevice: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var rssi: Int
    var looksLikeWatch: Bool { name.localizedCaseInsensitiveContains("watch") }
}

/// Locks protected apps when your Apple Watch moves away from this Mac.
///
/// It only ever locks: a nearby watch never unlocks anything. The watch's
/// signal strength is read over Bluetooth on this Mac and goes nowhere else.
final class WatchProximity: NSObject, ObservableObject {
    static let shared = WatchProximity()

    enum Status: Equatable {
        case off
        case bluetoothOff
        case notAllowed
        case unsupported
        case notChosen
        case searching
        case near(rssi: Int)
        case away
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var candidates: [NearbyDevice] = []
    @Published private(set) var isChoosing = false

    /// Called once each time the watch moves out of range.
    var onMovedAway: (() -> Void)?

    private var central: CBCentralManager?
    private var watch: CBPeripheral?
    private var rssiTimer: Timer?
    private var lastReading: Date?
    private var weakReadings = 0
    private var isAway = false
    private var cancellable: AnyCancellable?
    private var seen: [UUID: NearbyDevice] = [:]
    private var lastPublished = Date.distantPast
    private var lastScanReading = Date.distantPast

    private static let weakReadingsBeforeAway = 3
    private static let silenceBeforeAway: TimeInterval = 30
    /// How much stronger than the threshold the signal must be to count as back.
    private static let hysteresis = 5

    private var settings: AppSettings { SettingsStore.shared.settings }

    private override init() {
        super.init()
    }

    func start() {
        cancellable = SettingsStore.shared.$settings
            .map { "\($0.useWatchProximity)|\($0.watchIdentifier?.uuidString ?? "")" }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.apply() }
    }

    // MARK: Choosing a watch

    func beginChoosing() {
        isChoosing = true
        seen = [:]
        candidates = []
        apply()
    }

    func endChoosing() {
        isChoosing = false
        seen = [:]
        candidates = []
        apply()
    }

    func choose(_ device: NearbyDevice) {
        SettingsStore.shared.settings.watchIdentifier = device.id
        SettingsStore.shared.settings.watchName = device.name
        endChoosing()
    }

    func forgetWatch() {
        SettingsStore.shared.settings.watchIdentifier = nil
        SettingsStore.shared.settings.watchName = nil
    }

    // MARK: Monitoring

    private func apply() {
        let wanted = isChoosing || (settings.useWatchProximity && settings.watchIdentifier != nil)
        guard wanted else {
            stopMonitoring()
            status = settings.useWatchProximity ? .notChosen : .off
            return
        }
        if central == nil {
            // Creating the manager asks for Bluetooth access the first time.
            central = CBCentralManager(delegate: self, queue: .main)
            return
        }
        guard let central, central.state == .poweredOn else {
            updateStatus(for: central?.state ?? .unknown)
            return
        }
        central.stopScan()
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])

        if settings.useWatchProximity, let id = settings.watchIdentifier {
            if watch?.identifier != id {
                disconnect()
                if let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first {
                    connect(peripheral)
                }
            }
            if case .near = status {} else if !isAway { status = .searching }
            startTimer()
        } else {
            disconnect()
            rssiTimer?.invalidate()
            rssiTimer = nil
            status = settings.useWatchProximity ? .notChosen : .off
        }
    }

    private func stopMonitoring() {
        central?.stopScan()
        disconnect()
        rssiTimer?.invalidate()
        rssiTimer = nil
        lastReading = nil
        weakReadings = 0
        isAway = false
    }

    private func connect(_ peripheral: CBPeripheral) {
        watch = peripheral
        peripheral.delegate = self
        central?.connect(peripheral)
    }

    private func disconnect() {
        if let watch, watch.state != .disconnected { central?.cancelPeripheralConnection(watch) }
        watch = nil
    }

    private func startTimer() {
        guard rssiTimer == nil else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        rssiTimer = timer
        lastReading = Date()
    }

    private func tick() {
        if let watch, watch.state == .connected { watch.readRSSI() }
        if let id = settings.watchIdentifier, watch == nil || watch?.state == .disconnected,
           let peripheral = central?.retrievePeripherals(withIdentifiers: [id]).first {
            connect(peripheral)
        }
        // No signal at all for a while: the watch is out of reach.
        if let lastReading, Date().timeIntervalSince(lastReading) > Self.silenceBeforeAway {
            movedAway()
        }
    }

    private func handle(rssi: Int) {
        guard rssi != 127, rssi < 0 else { return }
        lastReading = Date()
        let threshold = settings.watchRSSIThreshold
        if rssi < threshold {
            weakReadings += 1
            if weakReadings >= Self.weakReadingsBeforeAway { movedAway() }
            if !isAway { status = .near(rssi: rssi) }
        } else {
            weakReadings = 0
            if isAway, rssi < threshold + Self.hysteresis { return }
            if isAway { Log.watch.info("Apple Watch is back in range") }
            isAway = false
            status = .near(rssi: rssi)
        }
    }

    private func movedAway() {
        guard !isAway else { return }
        isAway = true
        status = .away
        Log.watch.info("Apple Watch moved away")
        onMovedAway?()
    }

    private func updateStatus(for state: CBManagerState) {
        switch state {
        case .poweredOff: status = .bluetoothOff
        case .unauthorized: status = .notAllowed
        case .unsupported: status = .unsupported
        default: status = .searching
        }
    }

    private func discovered(_ peripheral: CBPeripheral, advertisement: [String: Any], rssi: Int) {
        let now = Date()
        // Advertisements arrive many times a second; while not connected,
        // one reading a second is plenty.
        if peripheral.identifier == settings.watchIdentifier, watch?.state != .connected,
           now.timeIntervalSince(lastScanReading) >= 1 {
            lastScanReading = now
            handle(rssi: rssi)
        }
        guard isChoosing, rssi != 127 else { return }
        let name = peripheral.name ?? advertisement[CBAdvertisementDataLocalNameKey] as? String
        guard let name, !name.isEmpty else { return }
        seen[peripheral.identifier] = NearbyDevice(id: peripheral.identifier, name: name, rssi: rssi)
        guard now.timeIntervalSince(lastPublished) >= 0.5 else { return }
        lastPublished = now
        candidates = seen.values.sorted {
            ($0.looksLikeWatch ? 1 : 0, $0.rssi) > ($1.looksLikeWatch ? 1 : 0, $1.rssi)
        }
    }
}

extension WatchProximity: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            if state == .poweredOn {
                apply()
            } else {
                updateStatus(for: state)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let value = RSSI.intValue
        nonisolated(unsafe) let peripheral = peripheral
        nonisolated(unsafe) let advertisement = advertisementData
        MainActor.assumeIsolated {
            discovered(peripheral, advertisement: advertisement, rssi: value)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        nonisolated(unsafe) let peripheral = peripheral
        MainActor.assumeIsolated {
            Log.watch.info("Connected to the Apple Watch")
            peripheral.readRSSI()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        MainActor.assumeIsolated {
            Log.watch.info("Apple Watch disconnected")
        }
    }
}

extension WatchProximity: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else { return }
        let value = RSSI.intValue
        MainActor.assumeIsolated { handle(rssi: value) }
    }
}
