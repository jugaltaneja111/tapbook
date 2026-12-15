import Foundation

struct PortablePreferences: Codable {
    private static var protection: Data.WritingOptions {
        #if os(iOS)
        return [.atomic, .completeFileProtection]
        #else
        return .atomic
        #endif
    }

    private static let strings = ["tapbook.stars", "tapbook.appearance", "accent", "tap.order", "historyPeriod", "analyticsPeriod"]
    private static let flags = ["tap.recall", "historyWalletLabels", "tapbook.calc", "tapbook.ring", "haptics", "askWallet", "todayOnly", "hideWidget", "mask"]
    let text: [String: String]
    let switches: [String: Bool]
    let templates: [TapTemplate]

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    static var recovery: URL { folder.appendingPathComponent("BeforeRestore.tapbook") }

    private static func allowed(_ key: String) -> Bool {
        strings.contains(key) || key.hasPrefix("categoryLimit.")
    }

    static func capture(defaults: UserDefaults = .standard, folder: URL = PortablePreferences.folder) throws -> Self {
        var values: [String: String] = [:]
        for (key, value) in defaults.dictionaryRepresentation() where allowed(key) {
            values[key] = value as? String
        }
        var flags: [String: Bool] = [:]
        for key in Self.flags where defaults.object(forKey: key) != nil {
            flags[key] = defaults.bool(forKey: key)
        }
        let url = folder.appendingPathComponent("TapTemplates.json")
        let templates: [TapTemplate]
        do { templates = try JSONDecoder().decode([TapTemplate].self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { templates = [] }
        return Self(text: values, switches: flags, templates: templates)
    }

    func apply(defaults: UserDefaults = .standard, folder: URL = PortablePreferences.folder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("TapTemplates.json")
        try JSONEncoder().encode(templates).write(to: file, options: Self.protection)
        for key in defaults.dictionaryRepresentation().keys where Self.allowed(key) {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in text where Self.allowed(key) { defaults.set(value, forKey: key) }
        for key in Self.flags { defaults.set(switches[key], forKey: key) }
    }

    static func backup(_ store: ExpenseStore) throws -> Data {
        var archive = try store.checkedArchive()
        try ExpenseStore.validate(archive)
        archive.personalisation = try JSONEncoder().encode(capture())
        return try ArchiveCoding.encode(archive)
    }

    static func restore(_ data: Data, store: ExpenseStore?) throws {
        let archive = try ArchiveCoding.decode(data)
        try ExpenseStore.validate(archive)
        guard !archive.wallets.isEmpty, !archive.categories.isEmpty else {
            throw StoreError.archive("Backup has no wallets or categories.")
        }
        let next = try archive.personalisation.map { try JSONDecoder().decode(Self.self, from: $0) }
        let previous = try capture()
        do {
            if let store {
                try store.replace(with: archive) { current in
                    var copy = current
                    try ExpenseStore.validate(copy)
                    copy.personalisation = try JSONEncoder().encode(previous)
                    let safety = try ArchiveCoding.encode(copy)
                    try safety.write(to: recovery, options: Self.protection)
                    guard try Data(contentsOf: recovery) == safety else { throw StoreError.archive("Cannot verify safety copy.") }
                    try next?.apply()
                }
            } else {
                try next?.apply()
                try StoreHub.recover(archive)
            }
        } catch {
            try previous.apply()
            throw error
        }
    }
}

struct BackupSelection {
    let name: String
    let data: Data
    let entries: Int
    let exportedAt: Date

    init(file: URL) throws {
        let bytes = try Data(contentsOf: file, options: .uncached)
        let archive = try ArchiveCoding.decode(bytes)
        try ExpenseStore.validate(archive)
        if let payload = archive.personalisation {
            _ = try JSONDecoder().decode(PortablePreferences.self, from: payload)
        }
        name = file.lastPathComponent
        data = bytes
        entries = archive.transactions.count
        exportedAt = archive.exportedAt
    }
}
