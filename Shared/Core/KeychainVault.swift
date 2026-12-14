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
        let store = try ExpenseStore(directory: StoreLocation.resolve().directory)
        sharedStore = store
        return store
    }

    static func noteMutation() {
        let callback = onMutation
        DispatchQueue.main.async {
            callback?()
        }
    }

    static func resetForTests() {
        lock.lock()
        sharedStore = nil
        onMutation = nil
        lock.unlock()
    }
}
