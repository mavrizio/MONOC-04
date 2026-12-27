import AppKit
import Foundation
import SwiftUI

struct Axis: Identifiable, Codable {
    static let names = ["Occhio orizzontale", "Occhio verticale", "Palpebra", "Bocca", "Collo"]
    let id: Int
    var low = 1450
    var center = 1500
    var high = 1550
    var speed = 500
    var reversed = false
    var saved = false

    var valid: Bool { low >= 700 && low < center && center < high && high <= 2300 && (100...2500).contains(speed) }
    var name: String { Self.names[id] }

    func pulse(at percentage: Int) -> Int {
        let value = reversed ? -percentage : percentage
        return center + (value >= 0 ? high - center : center - low) * value / 100
    }
}

struct LidLimits: Codable, Equatable {
    var closed = 0
    var open = 0

    var valid: Bool { (700...2300).contains(closed) && (700...2300).contains(open) && closed != open }

    func pulse(at percentage: Int) -> Int {
        (closed * (100 - percentage) + open * percentage + 50) / 100
    }
}

struct ServoCommand {
    let axis: Int
    let percentage: Int
    let pulse: Int
}

enum FirmwareUpdatePhase {
    case preparing, downloading, backup, starting, transferring(sent: Int, total: Int)
    case finalizing, reconnecting, completed, failed(String)

    var title: String {
        switch self {
        case .preparing: return "Disabilitazione delle uscite"
        case .downloading: return "Download e verifica del firmware"
        case .backup: return "Backup della calibrazione"
        case .starting: return "Preparazione del C3"
        case .transferring: return "Trasferimento via USB"
        case .finalizing: return "Verifica dell’immagine sul C3"
        case .reconnecting: return "Riavvio e controllo della versione"
        case .completed: return "Aggiornamento completato"
        case .failed: return "Aggiornamento da verificare"
        }
    }

    var finished: Bool {
        switch self {
        case .completed, .failed: return true
        default: return false
        }
    }
}

struct FirmwareUpdateStatus {
    let version: String
    var phase: FirmwareUpdatePhase
}

@MainActor
final class Controller: ObservableObject {
    @Published var axes = Axis.names.indices.map { Axis(id: $0) }
    @Published var lid: LidLimits?
    @Published var ports: [String] = []
    @Published var selectedPort = ""
    @Published var version: String?
    @Published var pcaReady = false
    @Published var armed: Int?
    @Published private(set) var servoCommand: ServoCommand?
    @Published var status = "Collega MONOC al Mac tramite USB."
    @Published var busy = false
    @Published private(set) var autoplaySettings: AutoplaySettings?
    @Published private(set) var startupAnimation: StartupAnimation?
    @Published private(set) var draftPlaying = false
    @Published private(set) var draftPlayhead: Int?
    @Published private(set) var livePoseConfirmed = false
    @Published var firmwareUpdate: FirmwareUpdateStatus?
    @Published var release: Release?

    let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.5.4"
    private let serial = SerialLink()
    private var heartbeat: Task<Void, Never>?
    private var transferring = false
    private var quitting = false
    private var pendingMacroPose: MacroPose?
    private var macroPreviewTask: Task<Void, Never>?
    private var draftMonitor: Task<Void, Never>?

    func refresh() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        ports = names.filter { $0.hasPrefix("cu.usb") || $0.hasPrefix("cu.wchusb") }.sorted().map { "/dev/" + $0 }
        if !ports.contains(selectedPort) { selectedPort = ports.first ?? "" }
    }

    func connect() async {
        let path = selectedPort
        await perform {
            // An exclusive-open failure can mean another terminal owns the port.
            try await serial.openPort(path)
            do {
                try await probeFirmware()
            } catch {
                await serial.closePort()
                await clearConnection()
                guard SerialLink.isEspressifNativeUSB(path) else { throw error }
                status = "Il C3 non risponde. Tento un riavvio via USB."
                try await serial.resetNativeUSB(path)
                try await waitForFirmware(on: path, recoverOnce: false)
            }
            status = pcaReady ? "MONOC connesso. Uscite disabilitate." : "MONOC connesso. PCA9685 assente o non disponibile."
            startHeartbeat()
        }
    }

    private func probeFirmware() async throws {
        for attempt in 0..<3 {
            try await Task.sleep(for: .milliseconds(attempt == 0 ? 300 : 180))
            await serial.discardInput()
            do {
                try await readInfo(timeout: 0.7)
                if supportsAutoplay {
                    _ = try await serial.request("AUTO TAKE", timeout: 0.7)
                    try await readAutoplay()
                }
                if supportsStartupAnimation {
                    let response = try await serial.request("BOOT GET", timeout: 0.7)
                    try applyStartup(response)
                }
                return
            } catch {
                if attempt == 2 { throw error }
            }
        }
    }

    private func waitForFirmware(on port: String, recoverOnce: Bool) async throws {
        for attempt in 0..<8 {
            try await Task.sleep(for: .milliseconds(500))
            do {
                try await serial.openPort(port)
                try await probeFirmware()
                return
            } catch {
                await clearConnection()
                if attempt == 2, recoverOnce, SerialLink.isEspressifNativeUSB(port) {
                    try? await serial.resetNativeUSB(port)
                }
            }
        }
        throw MonocError.message("Il C3 non risponde dopo il riavvio. Verifica la porta USB e riprova.")
    }

    private func readInfo(timeout: TimeInterval = 2) async throws {
        let lines = try await serial.request("INFO", timeout: timeout)
        let header = lines.first?.split(separator: " ") ?? []
        guard header.count == 4, header[0] == "MONOC04", header[2] == "1", lines.count == 6 else {
            throw MonocError.message("Dispositivo o protocollo non riconosciuto.")
        }
        var readings: [Int: Axis] = [:]
        for line in lines.dropFirst() {
            if let axis = parseAxis(line) { readings[axis.id] = axis }
        }
        guard readings.count == 5 else { throw MonocError.message("Calibrazione ricevuta incompleta.") }
        let response = try? await serial.request("LIDINFO")
        lid = response?.first.flatMap(parseLid)
        axes = readings.values.sorted { $0.id < $1.id }
        version = String(header[1])
        pcaReady = header[3] == "1"
    }

    private func parseLid(_ line: String) -> LidLimits? {
        let fields = line.split(separator: " ")
        guard fields.count == 3, fields[0] == "LID",
              let closed = Int(fields[1]), let open = Int(fields[2]) else { return nil }
        let limits = LidLimits(closed: closed, open: open)
        return limits.valid || (closed == 0 && open == 0) ? limits : nil
    }

    private func parseAxis(_ line: String) -> Axis? {
        let fields = line.split(separator: " ")
        guard fields.first == "AXIS", fields.count == 8 else { return nil }
        let n = fields.dropFirst().compactMap { Int($0) }
        guard n.count == 7, axes.indices.contains(n[0]) else { return nil }
        let axis = Axis(id: n[0], low: n[1], center: n[2], high: n[3], speed: n[4], reversed: n[5] == 1, saved: n[6] == 1)
        return axis.valid ? axis : nil
    }

    func disconnect() async {
        await perform {
            if version != nil { _ = try? await serial.request(supportsAutoplay ? "AUTO TAKE" : "STOP") }
            await clearConnection()
            status = "Disconnesso."
        }
    }

    func prepareToQuit() async {
        quitting = true
        cancelMacroPreview()
        // Let an active transfer finish before closing the port during app termination.
        while busy {
            try? await Task.sleep(for: .milliseconds(100))
        }
        heartbeat?.cancel()
        if version != nil { _ = try? await serial.request(supportsAutoplay ? "AUTO TAKE" : "STOP", timeout: 0.6) }
        await clearConnection()
    }

    private func clearConnection() async {
        stopDraftMonitor()
        cancelMacroPreview()
        livePoseConfirmed = false
        heartbeat?.cancel()
        heartbeat = nil
        await serial.closePort()
        lid = nil
        autoplaySettings = nil
        startupAnimation = nil
        version = nil
        armed = nil
        servoCommand = nil
        pcaReady = false
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                if transferring { continue }
                do {
                    if supportsServoRelease && !busy {
                        let released = try await readServoRelease()
                        if released && !busy && armed != nil {
                            noteServoRelease()
                        }
                    } else {
                        _ = try await serial.request("PING", timeout: 0.6)
                    }
                } catch {
                    if busy || Task.isCancelled { continue }
                    status = "Connessione interrotta. Il firmware disabilita le uscite."
                    await clearConnection()
                }
            }
        }
    }

    func send(_ command: String, armState: Int? = nil, stops: Bool = false) async {
        await perform {
            if stops {
                stopDraftMonitor()
                livePoseConfirmed = false
                armed = nil
                servoCommand = nil
            }
            _ = try await serial.request(command)
            if stops || command == "NEUTRAL" || command.hasPrefix("PLAY ") {
                stopDraftMonitor()
                livePoseConfirmed = false
            }
            if stops, supportsAutoplay {
                try await readAutoplay()
            }
            if let armState {
                armed = armState
                let axis = armState == -2 ? 2 : armState
                servoCommand = positionCommand(axis: axis, percentage: axis == 2 && lid?.valid == true ? 100 : 0)
            }
            if command.hasPrefix("PLAY ") { servoCommand = nil }
            if command == "NEUTRAL", let armed {
                let axis = armed == -2 ? 2 : armed
                servoCommand = positionCommand(axis: axis, percentage: axis == 2 && lid?.valid == true ? 100 : 0)
            }
            status = stops ? "Uscite disabilitate." : "Comando eseguito."
        }
    }

    private func positionCommand(axis: Int, percentage: Int) -> ServoCommand {
        let pulse: Int
        if axis == 2, let lid, lid.valid {
            pulse = lid.pulse(at: percentage)
        } else {
            pulse = axes[axis].pulse(at: percentage)
        }
        return ServoCommand(axis: axis, percentage: percentage, pulse: pulse)
    }

    func move(axis: Int, percentage: Int) async {
        await perform {
            let command = axis == 2 && lid?.valid == true
                ? "LIDMOVE \(percentage)" : "MOVE \(axis) \(percentage)"
            _ = try await serial.request(command)
            servoCommand = positionCommand(axis: axis, percentage: percentage)
            status = "Posizione di prova inviata."
        }
    }

    func save(_ axis: Axis) async {
        await perform {
            guard axis.valid else { throw MonocError.message("Controlla limiti, centro e velocità.") }
            let response = try await serial.request("CAL \(axis.id) \(axis.low) \(axis.center) \(axis.high) \(axis.speed) \(axis.reversed ? 1 : 0)")
            guard let first = response.first, let saved = parseAxis(first), saved.id == axis.id else {
                throw MonocError.message("Salvataggio non confermato.")
            }
            axes[axis.id] = saved
            status = "Calibrazione salvata nel C3."
        }
    }

    func saveLid(_ limits: LidLimits) async {
        await perform {
            guard limits.valid else { throw MonocError.message("Imposta due posizioni distinte per la palpebra.") }
            let response = try await serial.request("LIDCAL \(limits.closed) \(limits.open)")
            guard response.first.flatMap(parseLid) == limits else {
                throw MonocError.message("Salvataggio della palpebra non confermato.")
            }
            lid = limits
            status = "Palpebra salvata. 0% chiusa, 100% aperta."
        }
    }

    var supportsMacros: Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 && !parts.lexicographicallyPrecedes([0, 3, 0])
    }

    var supportsTimeline: Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 && !parts.lexicographicallyPrecedes([0, 4, 0])
    }

    var supportsAutoplay: Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 && !parts.lexicographicallyPrecedes([0, 5, 0])
    }

    private var supportsStartupAnimation: Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 && !parts.lexicographicallyPrecedes([0, 5, 4])
    }

    private func applyStartup(_ response: [String]) throws {
        guard let line = response.first, let settings = StartupAnimation(reply: line) else {
            throw MonocError.message("Il C3 non ha restituito le impostazioni di accensione.")
        }
        startupAnimation = settings
    }

    func saveStartupAnimation(_ settings: StartupAnimation) async {
        await perform {
            guard supportsStartupAnimation, AutoplaySettings.validCode(settings.code), armed == nil else { return }
            do {
                let reply = try await serial.request("BOOT SET \(settings.enabled ? 1 : 0) \(settings.code)")
                try applyStartup(reply)
            } catch {
                throw MonocError.message("Impostazione di accensione non salvata. Se la macro è personalizzata, verifica di averla caricata sul C3.")
            }
            status = settings.enabled ? "Animazione di accensione salvata. Partirà al prossimo riavvio." :
                "Animazione di accensione disattivata."
        }
    }

    var supportsIndependentPupil: Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 && !parts.lexicographicallyPrecedes([0, 5, 3])
    }

    private var supportsServoRelease: Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 && !parts.lexicographicallyPrecedes([0, 5, 1])
    }

    private func readServoRelease() async throws -> Bool {
        let response = try await serial.request("STATE", timeout: 0.6)
        let fields = response.first?.split(separator: " ") ?? []
        guard fields.count == 3, fields[0] == "MOTION" else {
            throw MonocError.message("Il C3 non ha restituito lo stato dei servo.")
        }
        return fields[1] == "-1" && fields[2] == "1"
    }

    private func noteServoRelease() {
        cancelMacroPreview()
        armed = nil
        servoCommand = nil
        livePoseConfirmed = false
        status = "Animazione conclusa. Servo disabilitati."
    }

    private func readAutoplay() async throws {
        let response = try await serial.request("AUTO GET", timeout: 0.7)
        try applyAutoplay(response)
    }

    private func applyAutoplay(_ response: [String]) throws {
        guard let line = response.first, let settings = AutoplaySettings(reply: line) else {
            throw MonocError.message("Il C3 non ha restituito le impostazioni di Autoplay.")
        }
        autoplaySettings = settings
    }

    func saveAutoplay(_ settings: AutoplaySettings) async {
        await perform {
            guard supportsAutoplay, settings.valid, armed == nil else { return }
            let codes = settings.codes.isEmpty ? "-" : settings.codes.joined(separator: ",")
            do {
                let response = try await serial.request("AUTO SET \(settings.enabled ? 1 : 0) \(settings.seconds) \(codes)")
                try applyAutoplay(response)
            } catch {
                throw MonocError.message("Playlist non salvata. Verifica che le macro personalizzate siano già caricate sul C3.")
            }
            status = settings.enabled ? "Autoplay salvato. Puoi avviarlo o lasciarlo partire al prossimo riavvio." : "Autoplay disabilitato."
        }
    }

    func startAutoplay() async {
        await perform {
            guard supportsAutoplay, autoplaySettings?.enabled == true, pcaReady, uncalibratedAxes.isEmpty else { return }
            _ = try await serial.request("AUTO RUN")
            await clearConnection()
            status = "Autoplay affidato al C3. Riconnetti il Mac per riprendere il controllo."
        }
    }

    var uncalibratedAxes: [String] {
        axes.filter { axis in axis.id == 2 ? lid?.valid != true : !axis.saved }.map(\.name)
    }

    func playDraft(_ macro: MotionMacro, repeatPlayback: Bool) async {
        await perform {
            guard supportsTimeline, macro.validTimeline, armed == -2, pcaReady else { return }
            stopDraftMonitor()
            livePoseConfirmed = false
            do {
                _ = try await serial.request("TBEGIN \(macro.poses.count)", timeout: 1)
                for pose in macro.poses {
                    _ = try await serial.request("TPOINT \(pose.time) \(pose.wireAxes) \(pose.wirePupil)", timeout: 1)
                }
                _ = try await serial.request("TPLAY \(repeatPlayback ? 1 : 0)", timeout: 1)
                draftPlaying = true
                draftPlayhead = 0
                status = "Riproduzione della bozza dal C3."
                monitorDraft()
            } catch {
                _ = try? await serial.request("THALT", timeout: 0.6)
                throw error
            }
        }
    }

    func stopDraft() async {
        await perform {
            _ = try await serial.request("THALT", timeout: 0.7)
            stopDraftMonitor()
            status = "Riproduzione fermata. Gli assi mantengono la posizione."
        }
    }

    private func monitorDraft() {
        draftMonitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(130))
                guard !Task.isCancelled, let self else { return }
                do {
                    let response = try await serial.request("TSTATUS", timeout: 0.7)
                    guard !Task.isCancelled else { return }
                    let fields = response.first?.split(separator: " ") ?? []
                    guard fields.count == 3, fields[0] == "TIMELINE", let time = Int(fields[2]) else {
                        throw MonocError.message("Il C3 non ha confermato lo stato della timeline.")
                    }
                    draftPlayhead = time
                    if fields[1] == "0" {
                        let released = supportsServoRelease ? try await readServoRelease() : false
                        guard !Task.isCancelled else { return }
                        stopDraftMonitor()
                        if released {
                            noteServoRelease()
                        } else {
                            status = armed == -2 ? "Bozza terminata. Anteprima ancora attiva." : "Riproduzione della bozza terminata."
                        }
                        return
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    status = error.localizedDescription
                    return
                }
            }
        }
    }

    private func stopDraftMonitor() {
        draftMonitor?.cancel()
        draftMonitor = nil
        draftPlaying = false
    }

    func previewMacroPose(_ pose: MacroPose) {
        guard supportsMacros, (supportsTimeline || pose.pupil == nil), pose.valid, pcaReady, armed == -2, !draftPlaying, !busy, !quitting else { return }
        pendingMacroPose = pose
        guard macroPreviewTask == nil else { return }
        macroPreviewTask = Task { [weak self] in
            guard let self else { return }
            defer { macroPreviewTask = nil }
            while let next = pendingMacroPose, armed == -2, !busy, !quitting {
                pendingMacroPose = nil
                do {
                    let pupil = supportsTimeline ? " \(next.wirePupil)" : ""
                    _ = try await serial.request("POSE \(next.wireAxes)" + pupil, timeout: 0.6)
                    if !busy && !quitting { livePoseConfirmed = true }
                } catch {
                    pendingMacroPose = nil
                    if !busy && !quitting {
                        livePoseConfirmed = false
                        status = error.localizedDescription
                    }
                    return
                }
                // Keep only the newest target while the C3 catches up with the drag.
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    func cancelMacroPreview() {
        pendingMacroPose = nil
    }

    func uploadMacro(_ macro: MotionMacro) async {
        await perform {
            guard supportsMacros, macro.valid, armed == nil else { return }
            guard supportsTimeline || macro.poses.allSatisfy({ $0.pupil == nil }) else {
                throw MonocError.message("Per la traccia Pupilla serve il firmware 0.4.0.")
            }
            do {
                _ = try await serial.request("MBEGIN \(macro.code) \(macro.poses.count)")
                for pose in macro.poses {
                    let pupil = supportsTimeline ? " \(pose.wirePupil)" : ""
                    _ = try await serial.request("MPOINT \(pose.time) \(pose.wireAxes)" + pupil)
                }
                _ = try await serial.request("MSAVE")
            } catch {
                _ = try? await serial.request("STOP")
                throw MonocError.message("Caricamento di \(macro.code) non confermato. La copia sul Mac è disponibile.")
            }
            status = "Animazione salvata sul C3. Comando: PLAY \(macro.code)"
        }
    }

    func deleteMacro(code: String) async {
        await perform {
            guard supportsMacros, armed == nil else { return }
            _ = try await serial.request("MDELETE \(code)")
            status = "Animazione \(code) rimossa dal C3."
        }
    }

    func checkRelease() async {
        await perform {
            release = try await Release.latest()
            status = "Release pubblica \(release?.tagName ?? "") verificata su GitHub."
        }
    }

    func downloadApp() async {
        await perform {
            guard let release, release.isNewer(than: appVersion),
                  let asset = release.asset("MONOC-04-macOS.dmg") else { return }
            let data = try await asset.download(maximumSize: 128 * 1024 * 1024)
            let directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            let destination = directory.appendingPathComponent("MONOC-04-\(release.tagName)-macOS.dmg")
            try data.write(to: destination, options: .withoutOverwriting)
            guard NSWorkspace.shared.open(destination) else {
                throw MonocError.message("DMG salvato in Download. Apertura automatica fallita.")
            }
            status = "DMG aperto. Installa la nuova app dal disco."
        }
    }

    func updateFirmware() async {
        await perform {
            guard let version, let release, release.isNewer(than: version),
                  let asset = release.asset("MONOC-04-esp32c3.bin") else { return }
            let expectedVersion = String(release.tagName.dropFirst())
            let previousPort = selectedPort
            firmwareUpdate = FirmwareUpdateStatus(version: expectedVersion, phase: .preparing)
            do {
                try await installFirmware(asset, expectedVersion: expectedVersion, port: previousPort)
                firmwareUpdate?.phase = .completed
                status = "Firmware \(expectedVersion) verificato dopo il riavvio."
            } catch {
                firmwareUpdate?.phase = .failed(error.localizedDescription)
                throw error
            }
        }
    }

    private func installFirmware(_ asset: Release.Asset, expectedVersion: String, port: String) async throws {
        _ = try await serial.request(supportsAutoplay ? "AUTO TAKE" : "STOP")
        armed = nil
        servoCommand = nil
        firmwareUpdate?.phase = .downloading
        let data = try await asset.download(maximumSize: 0x140000)
        guard data.count > 23, data[0] == 0xe9, data[12] == 5, data[13] == 0 else {
            throw MonocError.message("Il file non è un'immagine applicativa ESP32-C3.")
        }
        firmwareUpdate?.phase = .backup
        try await readInfo()
        let directory = URL.applicationSupportDirectory.appendingPathComponent("MONOC-04", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let backup = directory.appendingPathComponent("calibrazione-\(UUID().uuidString).json")
        if let lid {
            struct CalibrationBackup: Encodable {
                let axes: [Axis]
                let lid: LidLimits
            }
            try encoder.encode(CalibrationBackup(axes: axes, lid: lid)).write(to: backup, options: .atomic)
        } else {
            try encoder.encode(axes).write(to: backup, options: .atomic)
        }
        firmwareUpdate?.phase = .starting
        transferring = true
        defer { transferring = false }
        do {
            _ = try await serial.request("UPDATE \(data.count)", timeout: 20)
            firmwareUpdate?.phase = .transferring(sent: 0, total: data.count)
            // Older firmware uses a 256-byte USB CDC receive queue. Hex doubles the payload.
            let chunkSize = 96
            for offset in stride(from: 0, to: data.count, by: chunkSize) {
                let end = min(offset + chunkSize, data.count)
                let chunk = data[offset..<end].map { String(format: "%02x", $0) }.joined()
                _ = try await serial.request("DATA " + chunk, timeout: 5)
                firmwareUpdate?.phase = .transferring(sent: end, total: data.count)
            }
            firmwareUpdate?.phase = .finalizing
            _ = try await serial.request("END", timeout: 10)
        } catch {
            _ = try? await serial.request("STOP")
            await clearConnection()
            throw error
        }
        firmwareUpdate?.phase = .reconnecting
        await clearConnection()
        do {
            try await waitForFirmware(on: port, recoverOnce: true)
        } catch {
            refresh()
            throw MonocError.message("Scrittura confermata. Il C3 non risponde dopo il riavvio. Ricollega MONOC per verificare la versione avviata.")
        }
        startHeartbeat()
        guard version == expectedVersion else {
            throw MonocError.message("Il C3 è ripartito con il firmware \(version ?? "sconosciuto"). Versione attesa \(expectedVersion).")
        }
    }

    private func perform(_ action: () async throws -> Void) async {
        guard !busy, !quitting else { return }
        cancelMacroPreview()
        busy = true
        defer { busy = false }
        do { try await action() }
        catch { status = error.localizedDescription }
    }
}
