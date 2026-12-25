import Darwin
import Foundation

enum MonocError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

actor SerialLink {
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
        cfsetspeed(&config, speed_t(B115200))
        guard tcsetattr(fd, TCSANOW, &config) == 0 else {
            Darwin.close(fd)
            throw MonocError.message("Configurazione seriale fallita.")
        }
        tcflush(fd, TCIOFLUSH)
        descriptor = fd
    }

    func closePort() {
        if descriptor >= 0 { Darwin.close(descriptor) }
        descriptor = -1
        pending.removeAll()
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
                if line.hasPrefix("MONOC04 ") || line.hasPrefix("AXIS ") || line.hasPrefix("LID ") { reply.append(line) }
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
