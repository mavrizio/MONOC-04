import Darwin
import Foundation
import IOKit

enum MonocError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

actor SerialLink {
    // Darwin defines TIOCMSET with _IOW('t', 109, int).
    private static let setModemLines: UInt = 0x8004_746D
    private static let rts: Int32 = 0x004

    private var descriptor: Int32 = -1
    private var pending = Data()

    func openPort(_ path: String) throws {
        closePort()
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw MonocError.message("Impossibile aprire la porta USB.") }
        var config = termios()
        guard ioctl(fd, TIOCEXCL) == 0, tcgetattr(fd, &config) == 0 else {
            Darwin.close(fd)
            throw MonocError.message("Porta occupata o non configurabile.")
        }
        cfmakeraw(&config)
        config.c_cflag |= tcflag_t(CLOCAL | CREAD)
        config.c_cflag &= ~tcflag_t(HUPCL | CRTSCTS | CDTR_IFLOW | CDSR_OFLOW | CCAR_OFLOW | MDMBUF)
        cfsetspeed(&config, speed_t(B115200))
        guard tcsetattr(fd, TCSANOW, &config) == 0 else {
            Darwin.close(fd)
            throw MonocError.message("Configurazione seriale fallita.")
        }
        descriptor = fd
        if Self.isEspressifNativeUSB(path) {
            do {
                try modemLines(0)
            } catch {
                closePort()
                throw error
            }
        }
        discardInput()
    }

    func closePort() {
        if descriptor >= 0 { Darwin.close(descriptor) }
        descriptor = -1
        pending.removeAll()
    }

    func discardInput() {
        pending.removeAll()
        if descriptor >= 0 { tcflush(descriptor, TCIFLUSH) }
    }

    func resetNativeUSB(_ path: String) async throws {
        guard Self.isEspressifNativeUSB(path) else {
            throw MonocError.message("Reset USB disponibile solo per la porta USB nativa Espressif.")
        }
        try openPort(path)
        defer { closePort() }
        // USB Serial/JTAG: RTS asserted with DTR clear resets into normal boot.
        try modemLines(Self.rts)
        defer { try? modemLines(0) }
        try await Task.sleep(for: .milliseconds(200))
        try modemLines(0)
    }

    private func modemLines(_ value: Int32) throws {
        var lines = value
        let result = withUnsafeMutablePointer(to: &lines) { ioctl(descriptor, Self.setModemLines, $0) }
        if result != 0 {
            throw MonocError.message("macOS non ha accettato il comando DTR/RTS.")
        }
    }

    nonisolated static func isEspressifNativeUSB(_ path: String) -> Bool {
        guard let matching = IOServiceMatching("IOSerialBSDClient") else { return false }
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &services) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(services) }
        while case let service = IOIteratorNext(services), service != 0 {
            defer { IOObjectRelease(service) }
            let dialout = IORegistryEntryCreateCFProperty(service, "IOCalloutDevice" as CFString, kCFAllocatorDefault, 0)
            guard dialout?.takeRetainedValue() as? String == path else { continue }
            let flags = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            func usbID(_ key: String) -> Int? {
                IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault, flags) as? Int
            }
            return usbID("idVendor") == 0x303A && usbID("idProduct") == 0x1001
        }
        return false
    }

    func request(_ command: String, timeout: TimeInterval = 2) throws -> [String] {
        guard descriptor >= 0 else { throw MonocError.message("MONOC scollegato.") }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let bytes = Array((command + "\n").utf8)
        try bytes.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                try ready(Int16(POLLOUT), deadline: deadline)
                let count = Darwin.write(descriptor, buffer.baseAddress!.advanced(by: sent), buffer.count - sent)
                if count > 0 { sent += count }
                else if count < 0 && errno != EAGAIN && errno != EINTR {
                    throw MonocError.message("Scrittura seriale interrotta.")
                }
            }
        }
        var reply: [String] = []
        while true {
            while let end = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[..<end], as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                pending.removeSubrange(...end)
                if line == "OK" { return reply }
                if line == "ERR" { throw MonocError.message("Comando rifiutato dal firmware.") }
                if line.hasPrefix("MONOC04 ") || line.hasPrefix("AXIS ") || line.hasPrefix("LID ") || line.hasPrefix("TIMELINE ") || line.hasPrefix("AUTOPLAY ") || line.hasPrefix("MOTION ") || line.hasPrefix("STARTUP ") { reply.append(line) }
            }
            try ready(Int16(POLLIN), deadline: deadline)
            var buffer = [UInt8](repeating: 0, count: 512)
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count > 0 { pending.append(contentsOf: buffer.prefix(count)) }
            else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                throw MonocError.message("Connessione USB interrotta.")
            }
            guard pending.count < 8192, reply.count <= 6 else {
                throw MonocError.message("Risposta seriale non valida.")
            }
        }
    }

    private func ready(_ events: Int16, deadline: TimeInterval) throws {
        while true {
            let time = deadline - ProcessInfo.processInfo.systemUptime
            guard time > 0 else { throw MonocError.message("Nessuna risposta dal dispositivo.") }
            var item = pollfd(fd: descriptor, events: events, revents: 0)
            let result = poll(&item, 1, Int32((time * 1000).rounded(.up)))
            if result > 0 && item.revents & events != 0 { return }
            if result < 0 && errno == EINTR { continue }
            throw MonocError.message(result == 0 ? "Nessuna risposta dal dispositivo." : "Porta USB non disponibile.")
        }
    }
}
