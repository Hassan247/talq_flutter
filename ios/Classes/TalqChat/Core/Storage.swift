import CryptoKit
import Foundation
import Security

/// Small secrets: the session, and the id that tells this phone apart.
protocol Secrets {
    func read(_ key: String) -> String?
    func write(_ key: String, _ value: String?)
}

struct Keychain: Secrets {
    /// Each workspace has its own.
    let space: String
    private var service: String { "app.usetalq.sdk.\(space)" }

    func read(_ key: String) -> String? { Self.find([kSecAttrService: service, kSecAttrAccount: key]) }

    func write(_ key: String, _ value: String?) {
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key]
        SecItemDelete(item as CFDictionary)
        guard let value else { return }
        var new = item
        new[kSecValueData] = Data(value.utf8)
        new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(new as CFDictionary, nil)
    }

    private static func find(_ item: [CFString: Any]) -> String? {
        var query = item
        query[kSecClass] = kSecClassGenericPassword
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The id the Flutter and React Native SDKs gave this phone before they
    /// used this one, so nobody loses their chats in the update.
    static func earlierDeviceId() -> String? {
        let flutter = find([kSecAttrService: "flutter_secure_storage_service", kSecAttrAccount: "talq_device_id_v2"])
        let expo = ["app:no-auth", "app"].lazy.compactMap { find([kSecAttrService: $0, kSecAttrAccount: Data("talq_device_id".utf8)]) }.first
        return [flutter, expo].compactMap { $0 }.first { !$0.isEmpty }
    }
}

/// What was last seen, so the chat opens with something in it.
struct Snapshot: Codable {
    /// Who it belongs to, as the app named them.
    var owner: String?
    var visitor: Visitor?
    var workspace: Workspace?
    var faqs: [Faq] = []
    var rooms: [Room] = []
    var messages: [String: [Message]] = [:]
}

protocol SnapshotStore {
    func load() -> Snapshot?
    func save(_ snapshot: Snapshot?)
}

/// One file on this phone. It is left out of backups.
final class SnapshotFile: SnapshotStore {
    private let file: URL
    private let queue = DispatchQueue(label: "app.usetalq.sdk.snapshot", qos: .utility)

    init(name: String) { file = Files.home.appendingPathComponent("\(name).json") }

    /// A short name for a key, which itself is not written down.
    static func name(for apiKey: String) -> String { SHA256.hash(data: Data(apiKey.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() }

    func load() -> Snapshot? {
        queue.sync { try? Data(contentsOf: file) }.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
    }

    func save(_ snapshot: Snapshot?) {
        queue.async { [file] in
            guard let snapshot else { try? FileManager.default.removeItem(at: file); return }
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}

enum Files {
    static let home = folder(.applicationSupportDirectory, "Talq")
    /// Photos and documents on their way.
    static let outbox: URL = {
        let folder = home.appendingPathComponent("Outbox")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    /// Documents that were opened.
    static let opened = folder(.cachesDirectory, "TalqFiles")

    private static func folder(_ place: FileManager.SearchPathDirectory, _ name: String) -> URL {
        var url = FileManager.default.urls(for: place, in: .userDomainMask)[0].appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    /// Keeps a file for sending. Its own name stays on the phone.
    static func keep(_ data: Data, as name: String) throws -> String {
        let path = "\(UUID().uuidString)/\(name)"
        let file = outbox.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return path
    }

    static func drop(_ path: String?) {
        guard let folder = path?.split(separator: "/").first else { return }
        try? FileManager.default.removeItem(at: outbox.appendingPathComponent(String(folder)))
    }

    static func clear() {
        for folder in [outbox, opened] {
            let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            items.forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }
}
