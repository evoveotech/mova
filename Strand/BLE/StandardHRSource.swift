import Foundation
import Combine
import CoreBluetooth
import PolarProtocol
import WhoopProtocol
import WhoopStore

/// An ISOLATED standard-Bluetooth Heart-Rate source for generic HR straps
/// (Polar / Wahoo / Coospo / Garmin HRM / Amazfit Helio broadcast) that expose the standard
/// BLE Heart Rate Service (0x180D) with the Heart Rate Measurement characteristic (0x2A37).
///
/// WHOOP-FIRST ISOLATION: this class runs its OWN `CBCentralManager` and never imports, calls, or
/// shares state with `BLEManager`. The WHOOP path cannot regress because of anything here — the two
/// CoreBluetooth flows are fully independent. The only shared surfaces are `LiveState` (so the
/// existing Live UI shows the strap's HR) and the `persist` closure (wired by the app to
/// `StreamStore.insert`). The pure HR→Streams mapping lives in `WhoopStore.StandardHRMapping` so it
/// can be unit-tested away from CoreBluetooth.
@MainActor
public final class StandardHRSource: NSObject, ObservableObject {

    // MARK: - Public model

    /// A generic HR strap seen during a scan.
    public struct DiscoveredStrap: Identifiable, Equatable {
        public let id: UUID
        public let name: String
        public let rssi: Int
    }

    /// Straps discovered during the current scan, keyed by peripheral identifier, ordered by proximity —
    /// strongest signal (closest) FIRST — so the strap the user is standing next to surfaces at the top of
    /// a crowded gym list. Maintained by `upsertByProximity`.
    @Published public private(set) var discovered: [DiscoveredStrap] = []

    /// Upsert a freshly-seen strap into the discovered list (same peripheral id updates in place with the
    /// newest RSSI) and keep it ordered by proximity — strongest RSSI first. Pure so the dedup + ordering
    /// contract is unit-testable without CoreBluetooth. Live RSSI is noisy, so a busy list can reorder as
    /// signals fluctuate; that's the accepted cost of "closest first" and matches every BLE scanner UI.
    nonisolated static func upsertByProximity(_ list: [DiscoveredStrap], _ strap: DiscoveredStrap) -> [DiscoveredStrap] {
        var out = list
        if let idx = out.firstIndex(where: { $0.id == strap.id }) {
            out[idx] = strap
        } else {
            out.append(strap)
        }
        // Stable descending by RSSI: a higher (less negative) dBm is closer. `sorted` is a stable sort in
        // Swift, so straps at equal RSSI keep their existing relative order (no needless churn).
        return out.sorted { $0.rssi > $1.rssi }
    }
    /// True while a scan is running (UI affordance).
    @Published public private(set) var scanning: Bool = false
    /// The connected strap's standard Battery Service (0x180F) level, 0–100, once read. nil until then
    /// or for a strap that doesn't expose the battery service. Surfaced on the device card the same way
    /// the WHOOP strap battery is. Cleared on disconnect/stop so a stale value can't outlive the link.
    @Published public private(set) var batteryPct: Int? = nil

    // MARK: - Standard BLE UUIDs

    private static let heartRateService = CBUUID(string: "180D")
    private static let heartRateMeasurement = CBUUID(string: "2A37")
    /// Standard Battery Service + Battery Level characteristic (a generic strap usually exposes these).
    private static let batteryService = CBUUID(string: "180F")
    private static let batteryLevel = CBUUID(string: "2A19")

    // Standard fitness-sensor services + measurement characteristics — discovered and subscribed
    // ADDITIVELY alongside HR if the connected device exposes them (a footpod / bike speed-cadence sensor
    // / power meter). A device without these simply yields no such characteristic; the HR path is wholly
    // unaffected. Speed/cadence/power surface on `LiveState.sensor*`, NEVER on `heartRate`.
    private static let rscService = CBUUID(string: "1814")           // Running Speed and Cadence
    private static let rscMeasurement = CBUUID(string: "2A53")
    private static let cscService = CBUUID(string: "1816")           // Cycling Speed and Cadence
    private static let cscMeasurement = CBUUID(string: "2A5B")
    private static let cpsService = CBUUID(string: "1818")           // Cycling Power
    private static let cpsMeasurement = CBUUID(string: "2A63")
    /// The three fitness-sensor measurement characteristics we read, mapped to their UUID16 short form.
    private static let fitnessSensorChars: [(CBUUID, String)] = [
        (rscMeasurement, "2A53"), (cscMeasurement, "2A5B"), (cpsMeasurement, "2A63"),
    ]
    private static func fitnessSensorUUID16(for uuid: CBUUID) -> String? {
        fitnessSensorChars.first(where: { $0.0 == uuid })?.1
    }

    // Polar Measurement Data (PMD) — an ADDITIVE lane for Polar straps (spec 001). A Polar device still
    // registers `.liveBLE` and streams HR (+ R-R on chest straps) over the standard service; when the
    // connected strap also exposes the proprietary-but-documented PMD service AND its model catalog lists
    // PPI (OH1 / Verity Sense — the optical bands that do NOT send R-R on 0x180D), we additionally request
    // the PPI stream so the band yields inter-beat intervals for HRV. Byte work lives in `PolarProtocol`
    // (`PmdControl` / `PmdDecoder` / `PolarModel`); nothing here hardcodes a frame.
    private static let pmdService = CBUUID(string: "FB005C80-02E7-F387-1CAD-8ACD2D8DF0C8")
    private static let pmdControlPoint = CBUUID(string: "FB005C81-02E7-F387-1CAD-8ACD2D8DF0C8")
    private static let pmdData = CBUUID(string: "FB005C82-02E7-F387-1CAD-8ACD2D8DF0C8")

    /// Derives instantaneous speed/cadence from successive CSC/CPS cumulative counters. Per-source so a
    /// reconnect / new session starts fresh (reset on stop/disconnect). Pure value type in WhoopProtocol.
    private var rateComputer = FitnessRateComputer()
    /// Logs the first fitness-sensor sample of a connection only; reset on stop/disconnect.
    private var loggedFirstSensor = false

    // MARK: - PMD (Polar) lane state

    /// The connected strap's Polar model, resolved from the advertised (scan) or peripheral name.
    /// `.unknown` for non-Polar straps and unrecognised Polar names — PMD requests are then
    /// catalog-driven (`.unknown` probes with GET_MEASUREMENT_SETTINGS instead of assuming).
    private var polarModel: PolarModel = .unknown
    /// The PMD control-point characteristic, retained so `stop()` can issue STOP_MEASUREMENT before
    /// the link drops — the measurement session is the reversible unit; nothing persists on the strap.
    private var pmdControlChar: CBCharacteristic?
    /// Logs the first PPI sample of a connection only; reset on stop/disconnect.
    private var loggedFirstPpi = false

    // MARK: - Dependencies (injected — no BLEManager reference)

    private let live: LiveState
    private let persist: (Streams) -> Void
    private let deviceId: String
    /// Optional hook fired with the strap's battery percent (0–100) whenever it's read off 0x2A19.
    /// Wired (via `SourceCoordinator`) into `LiveState.setBattery` so a generic strap surfaces its
    /// charge the same place the WHOOP strap does. Default no-op keeps the discovery-only scanner and
    /// existing call sites silent / compiling unchanged.
    private let onBattery: (Int) -> Void
    /// Diagnostic sink for the connect lifecycle. Wired (via `SourceCoordinator`) to the SAME strap-log
    /// sink `BLEManager` uses, so the generic-HR path is no longer invisible in a bug report (issue #421).
    /// Every line is prefixed `"HR-strap: "` so it's distinguishable from WHOOP lines in the shared log.
    /// Default no-op keeps existing call sites compiling and the discovery-only scanner silent.
    private let log: (String) -> Void

    /// Logs the FIRST HR sample of a connection only (never every notification); reset on stop/disconnect.
    private var loggedFirstHR = false

    // MARK: - CoreBluetooth state (OWN central, separate from WHOOP)

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    /// A peripheral asked to connect before `centralManagerDidUpdateState` reported `.poweredOn`.
    private var pendingConnectID: UUID?
    /// Peripherals retained by identifier so a chosen one survives until connection.
    private var seenPeripherals: [UUID: CBPeripheral] = [:]

    // MARK: - Sample buffer

    /// Buffered (hr, rr, contact, ts) readings, flushed to `persist` in batches to keep the write path off
    /// the per-notification hot loop. `contact` is nil for PMD-PPI samples — the PPI flags' polarity is
    /// unconfirmed on hardware (DEVICE_SUPPORT_ROADMAP §PMD), so they carry NO contact event rather than
    /// persist a state that might be inverted.
    private var buffer: [(hr: Int, rr: [Int], contact: StandardHRContact?, ts: Int)] = []
    private var lastFlush: Date = .init()
    /// Flush thresholds — whichever trips first.
    private let flushCount = 30
    private let flushInterval: TimeInterval = 30

    // MARK: - Init

    /// - Parameters:
    ///   - live: the shared `LiveState` the Live UI observes.
    ///   - deviceId: the datastore device id these samples are attributed to.
    ///   - persist: wired by the app to `store.insert(_, deviceId:)`. Called on the main actor.
    ///   - log: connect-lifecycle diagnostics sink, wired at the composition root to the same strap log
    ///     `BLEManager` writes to (issue #421). Defaults to a no-op so the discovery-only scanner and
    ///     existing call sites stay silent / compile unchanged.
    public init(live: LiveState,
                deviceId: String,
                persist: @escaping (Streams) -> Void,
                log: @escaping (String) -> Void = { _ in },
                onBattery: @escaping (Int) -> Void = { _ in }) {
        self.live = live
        self.deviceId = deviceId
        self.persist = persist
        self.log = log
        self.onBattery = onBattery
        super.init()
        // Dedicated queue-less central → callbacks arrive on the main queue, matching @MainActor.
        self.central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: - Scanning

    /// Begin scanning for generic HR straps advertising the 0x180D service.
    public func scan() {
        discovered.removeAll()
        seenPeripherals.removeAll()
        scanning = true
        log("HR-strap: scanning for standard heart-rate straps (0x180D)…")
        guard central.state == .poweredOn else {
            log("HR-strap: Bluetooth not powered on (state=\(central.state.rawValue)) — scan deferred until ready")
            return   // deferred until poweredOn
        }
        central.scanForPeripherals(withServices: [Self.heartRateService],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    /// Stop an in-progress scan.
    public func stopScan() {
        scanning = false
        if central.state == .poweredOn { central.stopScan() }
    }

    // MARK: - Connecting

    /// Connect to the chosen discovered strap and start streaming its HR.
    public func connect(_ id: UUID) {
        stopScan()
        // Before the radio is up a retrieve answers nothing even for a strap this device has been bonded
        // to for weeks, and the branch below would read that as "never seen" and arm a scan (#2433).
        // Park the intent instead: `centralManagerDidUpdateState` asks again once the answer means
        // something.
        guard central.state == .poweredOn else {
            pendingConnectID = id
            log("HR-strap: connect to \(id) deferred - Bluetooth not powered on (state=\(central.state.rawValue))")
            return
        }
        // Reach the peripheral directly: use the freshly-discovered handle if we have it, else ask
        // CoreBluetooth for the cached peripheral by identifier (a strap we've connected before). This is
        // what lets the active-strap switch CONNECT without depending on a fresh scan — the switchToStrap
        // path only ever scanned before, so a Polar etc. was discovered but never connected (#421).
        let p = seenPeripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
        guard let p else {
            // Never seen by this Mac/iPhone yet → remember it and scan; didDiscover connects it on sight.
            pendingConnectID = id
            log("HR-strap: strap \(id) not cached yet — scanning to find it")
            scan()
            return
        }
        seenPeripherals[id] = p
        peripheral = p
        p.delegate = self
        log("HR-strap: connecting to \(id)")
        central.connect(p, options: nil)
    }

    /// Tear down: cancel the peripheral connection and stop scanning. Idempotent.
    public func stop() {
        stopScan()
        pendingConnectID = nil
        stopPmdSession()
        if let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
        peripheral = nil
        loggedFirstHR = false         // a later reconnect should log its first sample again
        loggedFirstSensor = false
        resetPmdState()
        batteryPct = nil              // a stale charge must not outlive the link
        flush()                       // persist anything still buffered
        live.clearSensorMetrics()     // a stale speed/cadence/power panel must not outlive the link
        rateComputer.reset()          // next CSC/CPS packet is a first packet again (no carry-over)
        live.connected = false
    }

    // MARK: - Buffer / persistence

    private func enqueue(hr: Int, rr: [Int], contact: StandardHRContact?) {
        buffer.append((hr: hr, rr: rr, contact: contact, ts: Int(Date().timeIntervalSince1970)))
        if buffer.count >= flushCount || Date().timeIntervalSince(lastFlush) >= flushInterval {
            flush()
        }
    }

    private func flush() {
        guard !buffer.isEmpty else { lastFlush = Date(); return }
        for sample in buffer {
            persist(StandardHRMapping.samples(fromHR: sample.hr, rr: sample.rr,
                                               contact: sample.contact, at: sample.ts))
        }
        buffer.removeAll()
        lastFlush = Date()
    }

    // MARK: - Fitness-sensor ingest (additive — never touches HR / scoring)

    /// Decode one RSC/CSC/CPS measurement and fold it onto `LiveState`'s additive sensor channel. RSC
    /// carries speed + cadence directly; CSC/CPS carry cumulative counters that the rate computer turns
    /// into instantaneous speed/cadence; CPS carries power directly. A field we can't derive yet (a first
    /// CSC/CPS packet) is left as-is rather than zeroed, so the panel shows the last good value, not a
    /// fabricated 0. Nothing here writes `live.heartRate`, `live.rr`, the sample buffer, or any scorer.
    private func ingestFitnessSensor(uuid16: String, bytes: [UInt8]) {
        guard let reading = FitnessSensorDecode.decode(uuid16: uuid16, bytes) else { return }
        if !loggedFirstSensor {
            loggedFirstSensor = true
            log("HR-strap: receiving \(reading.kind.displayName) data — first reading")
        }
        // RSC: direct instantaneous speed + cadence.
        if let kmh = reading.speedKmh { live.sensorSpeedKmh = kmh }
        if let spm = reading.runningCadenceSpm { live.sensorCadence = Double(spm) }
        // CPS: direct instantaneous power.
        if let w = reading.instantaneousPowerWatts { live.sensorPowerWatts = w }
        // CSC / CPS: derive instantaneous speed/cadence from successive cumulative counters.
        let rates = rateComputer.update(reading)
        if let kmh = rates.speedKmh { live.sensorSpeedKmh = kmh }
        if let rpm = rates.crankRpm { live.sensorCadence = rpm }
    }

    // CB delegate callbacks live in the @preconcurrency extensions below. The queue-less central
    // delivers them on the main thread, so MainActor isolation is sound; @preconcurrency lets this
    // @MainActor type satisfy the nonisolated CoreBluetooth requirements (same pattern as BLEManager).
}

// MARK: - CBCentralManagerDelegate

extension StandardHRSource: @preconcurrency CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            // Replay any intent that arrived before the radio was ready.
            // The retrieve is re-issued HERE rather than trusting the one that ran while the state was
            // still `.unknown`: that one answers nothing even for a bonded strap, which used to drop this
            // replay into the scan branch and leave it unreachable off-screen, where iOS throttles
            // scanning hard (#2433).
            let parked = pendingConnectID
            let held = parked.flatMap { seenPeripherals[$0] }
            let fresh = held == nil
                ? parked.flatMap { central.retrievePeripherals(withIdentifiers: [$0]).first }
                : nil
            switch PendingConnect.replay(isPending: parked != nil,
                                         isHeld: held != nil,
                                         didRetrieve: fresh != nil,
                                         isScanning: scanning) {
            case .connect:
                if let id = parked, let p = held ?? fresh {
                    pendingConnectID = nil
                    seenPeripherals[id] = p
                    peripheral = p
                    p.delegate = self
                    log("HR-strap: connecting to \(id) - targeted (the radio was not up when it was asked for)")
                    central.connect(p, options: nil)
                }
            case .scan:
                central.scanForPeripherals(withServices: [Self.heartRateService],
                                           options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            case .discover:
                // Nothing to connect and no scan armed, because the intent was parked before the
                // retrieve. `scan()` arms `scanning` and `didDiscover` connects the parked id on sight.
                // Named, because this whole defect was read off log lines: a line that says a
                // connect could not be resolved is only useful if it says which device.
                if let id = parked { log("HR-strap: \(id) is not resolvable yet - discovering to find it") }
                scan()
            case .idle:
                break
            }
        default:
            // Radio off / unauthorized / resetting → the link is not live.
            live.connected = false
        }
    }

    public func centralManager(_ central: CBCentralManager,
                               didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any],
                               rssi RSSI: NSNumber) {
        let id = peripheral.identifier
        let firstSight = seenPeripherals[id] == nil   // not seen before this scan
        seenPeripherals[id] = peripheral
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = advName ?? peripheral.name ?? "Heart Rate Strap"
        if firstSight { log("HR-strap: found \(LiveState.logSafeDeviceName(name)) (\(id)) rssi \(RSSI.intValue)") }
        let strap = DiscoveredStrap(id: id, name: name, rssi: RSSI.intValue)
        discovered = Self.upsertByProximity(discovered, strap)
        // Identify a Polar strap the moment it's advertised so the PMD lane knows what to request on
        // connect (and can log the model's documented capability set). Non-Polar names leave .unknown.
        if PolarModel.isPolar(advertisedName: name) {
            polarModel = PolarModel.from(advertisedName: name)
            if firstSight, let line = PolarModel.debugIdentification(advertisedName: name) {
                log("HR-strap: \(line)")
            }
        }
        // If we were scanning specifically to reach this strap (a not-yet-cached active strap), connect now
        // that it's been seen — the switchToStrap path (#421).
        if pendingConnectID == id {
            pendingConnectID = nil
            connect(id)
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        log("HR-strap: connected — discovering services")
        peripheral.delegate = self
        // Resolve the Polar model from the GATT name too — the connect-by-identifier path never ran a
        // scan, so `didDiscover` may not have seen an advertised name for this strap.
        if polarModel == .unknown, PolarModel.isPolar(advertisedName: peripheral.name) {
            polarModel = PolarModel.from(advertisedName: peripheral.name)
            if let line = PolarModel.debugIdentification(advertisedName: peripheral.name) {
                log("HR-strap: \(line)")
            }
        }
        // Discover the HR service (unchanged) AND, additively, the standard Battery Service + the three
        // fitness-sensor services (RSC/CSC/CPS) + the Polar PMD service so a generic strap's charge AND
        // a connected footpod / bike speed-cadence sensor / power meter / a Polar band's PPI stream can
        // be surfaced. A device without any of these simply yields no such characteristic — the HR path
        // is wholly unaffected.
        peripheral.discoverServices([Self.heartRateService, Self.batteryService,
                                     Self.rscService, Self.cscService, Self.cpsService,
                                     Self.pmdService])
    }

    public func centralManager(_ central: CBCentralManager,
                               didFailToConnect peripheral: CBPeripheral, error: Error?) {
        log("HR-strap: WARNING failed to connect — \(error?.localizedDescription ?? "unknown error")")
        live.connected = false
    }

    public func centralManager(_ central: CBCentralManager,
                               didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if let error = error {
            log("HR-strap: disconnected — \(error.localizedDescription)")
        } else {
            log("HR-strap: disconnected (clean)")
        }
        loggedFirstHR = false   // a reconnect should log its first sample again
        loggedFirstSensor = false
        resetPmdState()         // the PMD session died with the link; a reconnect re-arms it
        batteryPct = nil        // a stale charge must not outlive the link
        flush()
        live.clearSensorMetrics()
        rateComputer.reset()
        live.connected = false
        if self.peripheral?.identifier == peripheral.identifier {
            self.peripheral = nil
        }
    }
}

// MARK: - CBPeripheralDelegate

extension StandardHRSource: @preconcurrency CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            log("HR-strap: WARNING service discovery failed — \(error.localizedDescription)")
            return
        }
        guard let services = peripheral.services else {
            log("HR-strap: services discovered but the list was empty")
            return
        }
        log("HR-strap: services discovered")
        if services.contains(where: { $0.uuid == Self.heartRateService }) {
            log("HR-strap: 0x180D heart-rate service FOUND")
        } else {
            log("HR-strap: 0x180D heart-rate service NOT FOUND — this strap may not expose standard HR")
        }
        for svc in services where svc.uuid == Self.heartRateService {
            peripheral.discoverCharacteristics([Self.heartRateMeasurement], for: svc)
        }
        // Additively read the battery level off 0x180F if the strap exposes it (low-risk, separate svc).
        for svc in services where svc.uuid == Self.batteryService {
            log("HR-strap: 0x180F battery service found — reading level")
            peripheral.discoverCharacteristics([Self.batteryLevel], for: svc)
        }
        // Additively discover the fitness-sensor measurement characteristics (RSC/CSC/CPS). Separate
        // services from HR — a device without them never reaches the sensor branch below.
        for svc in services where svc.uuid == Self.rscService {
            log("HR-strap: 0x1814 running speed/cadence service found")
            peripheral.discoverCharacteristics([Self.rscMeasurement], for: svc)
        }
        for svc in services where svc.uuid == Self.cscService {
            log("HR-strap: 0x1816 cycling speed/cadence service found")
            peripheral.discoverCharacteristics([Self.cscMeasurement], for: svc)
        }
        for svc in services where svc.uuid == Self.cpsService {
            log("HR-strap: 0x1818 cycling power service found")
            peripheral.discoverCharacteristics([Self.cpsMeasurement], for: svc)
        }
        // Polar PMD service — present only on Polar devices; additive like the sensor services above.
        for svc in services where svc.uuid == Self.pmdService {
            log("HR-strap: Polar PMD service found (\(polarModel.pmdDebugSummary))")
            peripheral.discoverCharacteristics([Self.pmdControlPoint, Self.pmdData], for: svc)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral,
                           didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error = error {
            log("HR-strap: WARNING characteristic discovery failed — \(error.localizedDescription)")
            return
        }
        guard let chars = service.characteristics else {
            log("HR-strap: characteristics discovered but the list was empty")
            return
        }
        // Battery Level (0x2A19): read it once and, if it supports notifications, subscribe so the card
        // updates as the strap drains. Kept entirely separate from the HR enablement below.
        for ch in chars where ch.uuid == Self.batteryLevel {
            peripheral.readValue(for: ch)
            if ch.properties.contains(.notify) { peripheral.setNotifyValue(true, for: ch) }
        }
        if chars.contains(where: { $0.uuid == Self.heartRateMeasurement }) {
            log("HR-strap: 0x2A37 measurement characteristic found — enabling notifications on 0x2A37")
        } else if service.uuid == Self.heartRateService {
            log("HR-strap: 0x2A37 measurement characteristic NOT FOUND — cannot read HR from this strap")
        }
        for ch in chars where ch.uuid == Self.heartRateMeasurement {
            peripheral.setNotifyValue(true, for: ch)
        }
        // Additively subscribe to any fitness-sensor measurement characteristic (RSC/CSC/CPS) this device
        // exposes. Notify-only, entirely separate from the HR enablement above.
        for ch in chars where Self.fitnessSensorUUID16(for: ch.uuid) != nil {
            log("HR-strap: fitness-sensor characteristic \(ch.uuid) found — enabling notifications")
            peripheral.setNotifyValue(true, for: ch)
        }
        if service.uuid == Self.pmdService {
            armPmd(peripheral: peripheral, chars: chars)
        }
    }

    // MARK: - PMD (Polar) lane

    /// Wire the PMD control point + data characteristic and request the stream the model catalog
    /// documents for HRV. Conservative per the roadmap's confirm-on-hardware notes:
    ///   • a model whose catalog lists PPI (OH1 / Verity Sense) gets REQUEST_MEASUREMENT_START(PPI);
    ///   • an unrecognised Polar model gets a READ-ONLY GET_MEASUREMENT_SETTINGS(PPI) probe — never a
    ///     stream start we can't confirm the device supports;
    ///   • a catalog-verified non-PPI model (H10/H9 — their R-R already rides 0x180D) gets no PMD write.
    private func armPmd(peripheral: CBPeripheral, chars: [CBCharacteristic]) {
        pmdControlChar = chars.first(where: { $0.uuid == Self.pmdControlPoint })
        guard let control = pmdControlChar else {
            log("HR-strap: PMD service present but control point missing — PPI lane off")
            return
        }
        // Control-point replies arrive as INDICATES; data frames as notifies.
        peripheral.setNotifyValue(true, for: control)
        if let data = chars.first(where: { $0.uuid == Self.pmdData }) {
            peripheral.setNotifyValue(true, for: data)
        } else {
            log("HR-strap: PMD data characteristic missing — PPI lane off")
            return
        }
        // The request bytes come from `PolarPmdControl.sessionRequest` — the single, unit-tested place
        // the start-vs-probe-vs-nothing decision lives (identical on Android).
        if let request = PolarPmdControl.sessionRequest(for: polarModel) {
            if let stream = polarModel.hrvPmdStream {
                log("HR-strap: requesting PMD \(stream.label) stream (\(polarModel.displayLabel))")
            } else {
                log("HR-strap: unrecognised Polar model — probing PPI support via GET_MEASUREMENT_SETTINGS")
            }
            peripheral.writeValue(Data(request), for: control, type: .withResponse)
        } else {
            log("HR-strap: \(polarModel.displayLabel) has no PMD HRV stream — R-R stays on 0x180D")
        }
    }

    /// Best-effort STOP_MEASUREMENT before the link drops (the reversible session unit). Skipped when the
    /// control point was never armed; the write is allowed to race the disconnect — losing it is harmless
    /// because the measurement dies with the link anyway.
    private func stopPmdSession() {
        guard let p = peripheral, let control = pmdControlChar,
              p.state == .connected else { return }
        log("HR-strap: stopping PMD \(polarModel.hrvPmdStream?.label ?? "ppi") stream")
        p.writeValue(Data(PolarPmdControl.stop(.ppi)), for: control, type: .withResponse)
    }

    /// Reset the PMD lane on stop/disconnect so a reconnect starts a clean session.
    private func resetPmdState() {
        pmdControlChar = nil
        loggedFirstPpi = false
        polarModel = .unknown
    }

    /// A control-point indicate reply `[0xF0, …]` — parsed for the log only. The response layout is
    /// per-SDK but not yet device-confirmed (DEVICE_SUPPORT_ROADMAP §PMD), so NOTHING branches on it.
    private func handlePmdControlReply(_ bytes: [UInt8]) {
        if let r = PolarPmdControl.parseResponse(bytes) {
            log("HR-strap: PMD control reply opcode=\(r.requestOpcode) " +
                "meas=\(r.measurement?.label ?? "?") status=\(r.status)\(r.isSuccess ? "" : " (non-success)")")
        } else {
            log("HR-strap: PMD control indicate (\(bytes.count)B) not a recognisable response — logged raw")
        }
    }

    /// A PMD data notification → PPI samples → the same LiveState + persist funnel the standard HR path
    /// feeds. A sample with `hr == 0` is the sensor reporting "no valid beat" — it is not data, so it is
    /// neither published nor persisted. A `blocker`-flagged interval is the sensor's own "unreliable"
    /// mark — kept OUT of the R-R stream (the one flag whose meaning is unambiguous across sources);
    /// `skinContact*` flags are surfaced nowhere because their polarity is unconfirmed on hardware.
    private func handlePpiFrame(_ bytes: [UInt8]) {
        guard let samples = PolarPmdDecoder.decodePPI(bytes), !samples.isEmpty else { return }
        if !loggedFirstPpi {
            loggedFirstPpi = true
            log("HR-strap: receiving PMD PPI data — first frame \(samples.count) sample(s)")
        }
        // The publish/persist gate is `PolarPpiSample.hrContribution` — the single tested expression
        // (identical on Android): hr == 0 contributes nothing; a blocker interval counts for HR only.
        for s in samples {
            guard let c = s.hrContribution else { continue }
            live.heartRate = c.hr
            live.setRRIntervals(c.rr)
            live.connected = true
            enqueue(hr: c.hr, rr: c.rr, contact: nil)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral,
                           didUpdateNotificationStateFor characteristic: CBCharacteristic,
                           error: Error?) {
        guard characteristic.uuid == Self.heartRateMeasurement else { return }
        if let error = error {
            log("HR-strap: WARNING enabling notifications FAILED — \(error.localizedDescription) — strap will send no HR data")
        } else {
            log("HR-strap: notifications enabled (isNotifying=\(characteristic.isNotifying))")
        }
    }

    public func peripheral(_ peripheral: CBPeripheral,
                           didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        // Battery Level (0x2A19): a single u8 percent. Surface it and notify the wired hook.
        if characteristic.uuid == Self.batteryLevel {
            if let pct = StandardBattery.parse([UInt8](value)) {
                log("HR-strap: battery \(pct)%")
                batteryPct = pct
                onBattery(pct)
            }
            return
        }
        // Fitness-sensor measurement (RSC/CSC/CPS) — surface speed/cadence/power ADDITIVELY on LiveState's
        // sensor channel, never on `heartRate`. Cumulative CSC/CPS counters feed the rate computer.
        if let uuid16 = Self.fitnessSensorUUID16(for: characteristic.uuid) {
            ingestFitnessSensor(uuid16: uuid16, bytes: [UInt8](value))
            return
        }
        // Polar PMD: control-point indicates are logged (never gated on); data frames decode to PPI.
        if characteristic.uuid == Self.pmdControlPoint {
            handlePmdControlReply([UInt8](value))
            return
        }
        if characteristic.uuid == Self.pmdData {
            handlePpiFrame([UInt8](value))
            return
        }
        guard characteristic.uuid == Self.heartRateMeasurement else { return }
        guard let parsed = StandardHeartRate.parse([UInt8](value)) else { return }
        // Log the FIRST sample of a connection only — proof that data is flowing — never every sample.
        if !loggedFirstHR {
            loggedFirstHR = true
            log("HR-strap: receiving data — first sample \(parsed.hr) bpm (rr beats: \(parsed.rr.count))")
        }
        live.heartRate = parsed.hr
        live.setRRIntervals(parsed.rr)
        live.connected = true
        enqueue(hr: parsed.hr, rr: parsed.rr, contact: parsed.contact)
    }
}
