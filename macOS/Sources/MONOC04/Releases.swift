import CryptoKit
import Foundation

struct Release: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadUrl: URL
        let digest: String?
        let size: Int

        enum CodingKeys: String, CodingKey {
            case name, digest, size
            case browserDownloadUrl = "browser_download_url"
        }

        func download(maximumSize: Int) async throws -> Data {
            guard size > 0, size <= maximumSize,
                  browserDownloadUrl.absoluteString.hasPrefix("https://github.com/mavrizio/MONOC-04/releases/download/"),
                  let digest, digest.hasPrefix("sha256:") else {
                throw MonocError.message("Metadati del file di release non validi.")
            }
            let (file, response) = try await URLSession.shared.download(from: browserDownloadUrl)
            defer { try? FileManager.default.removeItem(at: file) }
            let actualSize = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard (response as? HTTPURLResponse)?.statusCode == 200, actualSize == size else {
                throw MonocError.message("Download incompleto.")
            }
            let data = try Data(contentsOf: file)
            let calculated = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == "sha256:" + calculated else {
                throw MonocError.message("Il file scaricato non corrisponde al digest della release.")
            }
            return data
        }
    }

    let tagName: String
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case assets
    }

    static func latest() async throws -> Release {
        let url = URL(string: "https://api.github.com/repos/mavrizio/MONOC-04/releases/latest")!
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MonocError.message("Release pubblica non disponibile su GitHub.")
        }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func asset(_ name: String) -> Asset? { assets.first { $0.name == name } }

    func isNewer(than installed: String) -> Bool {
        func parts(_ value: String) -> [Int] {
            let fields = value.split(separator: ".", omittingEmptySubsequences: false)
            return fields.compactMap { Int($0) }
        }
        guard tagName.hasPrefix("v") else { return false }
        let latest = parts(String(tagName.dropFirst()))
        let current = parts(installed)
        return latest.count == 3 && current.count == 3 && current.lexicographicallyPrecedes(latest)
    }
}
