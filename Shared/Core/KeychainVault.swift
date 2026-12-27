import Foundation
import Security

enum KeychainVault {
    private static let service = "app.tapbook.sync"
    private static let snapshotAccount = "widget-snapshot"
    private static let probeAccount = "group-probe"
    private static let sharedSuffix = "tapbook.shared"

    private enum Cache {
        case none
        case group(String)
    }

    private static var cachedGroup: Cache?

    static func resetCacheForTests() {
        cachedGroup = nil
    }

    static func sharedGroup() -> String? {
        if let cachedGroup {
            if case let .group(id) = cachedGroup { return id }
            return nil
        }
        let resolved = discoverGroup()
        cachedGroup = resolved.map(Cache.group) ?? Cache.none
        return resolved
    }

    static func saveSnapshot(_ snapshot: WidgetSnapshot, group: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(snapshot) else { return }
        _ = save(data, account: snapshotAccount, group: group)
    }

    static func loadSnapshot(group: String? = nil) -> WidgetSnapshot? {
        guard let resolved = group ?? sharedGroup(),
              let data = load(account: snapshotAccount, group: resolved) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    static func publishWidgetPreferences(_ data: Data) {
        guard let group = sharedGroup() else { return }
        _ = save(data, account: "widget-visibility-v2", group: group)
    }

    static func widgetPreferences() -> WidgetOptions? {
        guard let group = sharedGroup(), let data = load(account: "widget-visibility-v2", group: group) else { return nil }
        return try? JSONDecoder().decode(WidgetOptions.self, from: data)
    }

    private static func discoverGroup() -> String? {
        var accessGroups: [String] = []
        var prefix: String?
        for bundle in SharedContainer.provisionBundles(startingFrom: .main) {
            guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
                  let data = try? Data(contentsOf: url) else { continue }
            accessGroups.append(contentsOf: SharedContainer.keychainAccessGroups(inProvisionData: data))
            if prefix == nil { prefix = SharedContainer.teamPrefix(inProvisionData: data) }
        }
        var candidates = SharedContainer.keychainCandidates(accessGroups: accessGroups, teamPrefix: prefix)
        if let probed = probeDefaultGroup() {
            let bundleID = Bundle.main.bundleIdentifier ?? ""
            let privateToThisBundle = !bundleID.isEmpty && probed.contains(bundleID) && !probed.contains(sharedSuffix)
            if !privateToThisBundle {
                candidates.append(probed)
            }
        }
        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate).inserted {
            if let actual = confirm(candidate) {
                return actual
            }
        }
        return nil
    }

    private static func probeDefaultGroup() -> String? {
        confirm(nil)
    }

    private static func confirm(_ group: String?) -> String? {
        var query = baseQuery(account: probeAccount, group: group)
        query[kSecValueData as String] = Data("ok".utf8)
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemAdd(query as CFDictionary, &result)
        if status == errSecDuplicateItem {
            var read = baseQuery(account: probeAccount, group: group)
            read[kSecReturnAttributes as String] = true
            read[kSecMatchLimit as String] = kSecMatchLimitOne
            guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess else { return nil }
        } else if status != errSecSuccess {
            return nil
        }
        guard let attributes = result as? [String: Any] else { return group }
        let actual = attributes[kSecAttrAccessGroup as String] as? String
        if let actual, !actual.isEmpty, !actual.contains("$") { return actual }
        return group
    }

    private static func load(account: String, group: String) -> Data? {
        var query = baseQuery(account: account, group: group)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func save(_ data: Data, account: String, group: String) -> Bool {
        let deleteQuery = baseQuery(account: account, group: group)
        SecItemDelete(deleteQuery as CFDictionary)
        var query = deleteQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    private static func baseQuery(account: String, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let group, !group.isEmpty {
            query[kSecAttrAccessGroup as String] = group
        }
        return query
    }
}

enum StoreSync {
    static func status(for location: ResolvedStore) -> StorageReport {
        if location.mode == .appGroup {
            return StorageReport(mode: .appGroup, groupID: location.groupID)
        }
        if let group = KeychainVault.sharedGroup() {
            return StorageReport(mode: .keychain, groupID: group)
        }
        return StorageReport(mode: .local, groupID: nil)
    }

    static func publish(_ snapshot: WidgetSnapshot) {
        guard let group = KeychainVault.sharedGroup() else { return }
        KeychainVault.saveSnapshot(snapshot, group: group)
    }
}

enum StoreHub {
    private static let lock = NSLock()
    private static var sharedStore: ExpenseStore?
    static var onMutation: (() -> Void)?

    static func openShared() throws -> ExpenseStore {
        lock.lock()
        defer { lock.unlock() }
        if let sharedStore { return sharedStore }
        let location = StoreLocation.resolve()
        let store = try StoreContinuity.open(location, local: StoreLocation.sandboxDirectory(), defaults: .standard)
        sharedStore = store
        return store
    }

    static func recover(_ archive: TapbookArchive) throws {
        lock.lock()
        defer { lock.unlock() }
        guard sharedStore == nil else {
            throw StoreError.invalid("Tapbook is already open. Restore from Settings instead.")
        }
        let location = StoreLocation.resolve()
        try StoreContinuity.recover(archive, at: location.directory)
        UserDefaults.standard.set(location.groupID ?? "local", forKey: StoreContinuity.key)
    }

    static func noteMutation() {
        let callback = onMutation
        if Thread.isMainThread { callback?() }
        else { DispatchQueue.main.async { callback?() } }
    }

    static func resetForTests() {
        lock.lock()
        sharedStore = nil
        onMutation = nil
        lock.unlock()
    }
}

enum StoreContinuity {
    static let key = "tapbook.lastStorage.v1"

    static func exists(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("tapbook.sqlite").path)
    }

    private static let parts = ["", "-wal", "-shm"]

    /// Renames tapbook.sqlite and its -wal and -shm files to tapbook-kept-<time>.sqlite so they
    /// no longer block this location. Nothing is deleted. Returns the new database file.
    @discardableResult
    static func setAside(_ folder: URL, now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        let stamp = Int(now.timeIntervalSince1970)
        var name = "tapbook-kept-\(stamp).sqlite"
        var attempt = 1
        while fm.fileExists(atPath: folder.appendingPathComponent(name).path) {
            attempt += 1
            name = "tapbook-kept-\(stamp)-\(attempt).sqlite"
        }
        var moved: [(URL, URL)] = []
        do {
            for part in parts {
                let from = folder.appendingPathComponent("tapbook.sqlite" + part)
                guard fm.fileExists(atPath: from.path) else { continue }
                let to = folder.appendingPathComponent(name + part)
                try fm.moveItem(at: from, to: to)
                moved.append((from, to))
            }
        } catch {
            for (from, to) in moved.reversed() { try? fm.moveItem(at: to, to: from) }
            throw error
        }
        return folder.appendingPathComponent(name)
    }

    private static func putBack(_ kept: URL, into folder: URL) {
        let fm = FileManager.default
        for part in parts {
            let from = URL(fileURLWithPath: kept.path + part)
            let to = folder.appendingPathComponent("tapbook.sqlite" + part)
            if fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) {
                try? fm.moveItem(at: from, to: to)
            }
        }
    }

    /// Installs a backup into a location that could not be opened. A database already there
    /// is kept under another name, and put back if the restore fails.
    static func recover(_ archive: TapbookArchive, at folder: URL) throws {
        try ExpenseStore.validate(archive)
        var kept: URL?
        if exists(folder) { kept = try setAside(folder) }
        do {
            try install(archive, at: folder)
        } catch {
            if let kept { putBack(kept, into: folder) }
            throw error
        }
    }

    /// Copies an old store into a new location. The old connection is closed before this returns.
    private static func copy(from source: URL, to target: URL) throws {
        let old = try ExpenseStore(directory: source, seedIfEmpty: false)
        try install(old.checkedArchive(), at: target)
    }

    static func install(_ archive: TapbookArchive, at folder: URL) throws {
        try ExpenseStore.validate(archive)
        guard !archive.wallets.isEmpty, !archive.categories.isEmpty else {
            throw StoreError.archive("This backup has no wallets or categories.")
        }
        // Build the new store beside the destination. Never replace an existing file.
        let fm = FileManager.default
        let stage = folder.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: stage) }
        let db = try ExpenseStore(directory: stage, seedIfEmpty: false)
        try db.replace(with: archive)
        let file = stage.appendingPathComponent("verified.sqlite")
        try db.writeStandaloneCopy(to: file)
        try verify(file, archive: archive)
        try fm.moveItem(at: file, to: folder.appendingPathComponent("tapbook.sqlite"))
    }

    private static func verify(_ url: URL, archive: TapbookArchive) throws {
        let check = try SQLiteConnection(path: url.path, standalone: true)
        defer { check.close() }
        let integrity = try check.query("PRAGMA quick_check")
        guard integrity.first?.text("quick_check") == "ok",
              try check.query("PRAGMA foreign_key_check").isEmpty else {
            throw StoreError.sqlite("The recovered database failed verification.")
        }
        for (table, count) in [("transactions", archive.transactions.count),
                               ("wallets", archive.wallets.count), ("categories", archive.categories.count)] {
            let rows = try check.query("SELECT COUNT(*) AS n FROM \(table) WHERE deleted_at IS NULL")
            guard rows.first?.int("n") == Int64(count) else {
                throw StoreError.sqlite("The recovered record count does not match.")
            }
        }
    }

    static func open(_ location: ResolvedStore, local: URL, defaults: UserDefaults) throws -> ExpenseStore {
        let current = location.groupID ?? "local"
        let previous = defaults.string(forKey: key)
        let target = location.directory
        let failure = StoreError.sqlite("Previous storage is unavailable or has changed. Retry with the original signing profile, or restore a saved backup below. Anything already stored here is kept as a separate copy.")
        if let previous, previous != current {
            guard !exists(target) else { throw failure }
            let source: URL?
            if previous == "local" {
                source = local
            } else {
                source = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: previous)?
                    .appendingPathComponent("Library/Tapbook")
            }
            guard let source, exists(source) else { throw failure }
            try copy(from: source, to: target)
            // The copy in this app's own folder would block a later switch back to it.
            if previous == "local" { try? setAside(local) }
        } else if previous != nil && !exists(target) {
            throw failure
        } else if previous == nil && current != "local" && !exists(target) && exists(local) {
            try copy(from: local, to: target)
            try? setAside(local)
        }
        // seedIfEmpty only fills a store with no wallets, categories, settings or expenses,
        // which also repairs a first launch that stopped before the starter lists were saved.
        let store = try ExpenseStore(directory: target, seedIfEmpty: true)
        let state = try store.checkedLists()
        guard !state.0.isEmpty, !state.1.isEmpty else { throw failure }
        defaults.set(current, forKey: key)
        return store
    }
}
