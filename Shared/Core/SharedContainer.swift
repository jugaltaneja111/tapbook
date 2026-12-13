import Foundation

struct ResolvedStore: Equatable {
    enum Mode: String, Equatable {
        case appGroup
        case local
    }

    var mode: Mode
    var directory: URL
    var groupID: String?
}

enum SharedContainer {
    static let preferredGroupID = "group.app.tapbook.shared"

    /// Profile groups first, sorted so the app and the widget choose the same one, then the built-in id.
    static func candidateGroupIDs(bundle: Bundle = .main) -> [String] {
        var fromProfiles: [String] = []
        for candidate in provisionBundles(startingFrom: bundle) {
            fromProfiles.append(contentsOf: groups(inProvisionOf: candidate))
        }
        var ids = uniqueGroupIDs(fromProfiles).sorted()
        if let listed = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            ids.append(contentsOf: listed)
        }
        ids.append(preferredGroupID)
        return uniqueGroupIDs(ids)
    }

    /// An extension bundle lives in App.app/PlugIns/Extension.appex. Two levels up is the app.
    static func containingAppBundleURL(from bundleURL: URL) -> URL? {
        let appURL = bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        guard appURL.pathExtension == "app", appURL.standardizedFileURL != bundleURL.standardizedFileURL else { return nil }
        return appURL
    }

    static func provisionBundles(startingFrom bundle: Bundle) -> [Bundle] {
        var bundles = [bundle]
        if let appURL = containingAppBundleURL(from: bundle.bundleURL),
           let appBundle = Bundle(url: appURL) {
            bundles.append(appBundle)
        }
        return bundles
    }

    static func uniqueGroupIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { id in
            guard !id.isEmpty, !id.contains("$"), seen.insert(id).inserted else { return false }
            return true
        }
    }

    static func groups(inProvisionOf bundle: Bundle) -> [String] {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return [] }
        return groups(inProvisionData: data)
    }

    /// Provisioning profiles are CMS blobs with a plaintext XML plist inside.
    static func groups(inProvisionData data: Data) -> [String] {
        guard let entitlements = entitlements(inProvisionData: data),
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        return uniqueGroupIDs(groups)
    }

    static func keychainAccessGroups(inProvisionData data: Data) -> [String] {
        guard let entitlements = entitlements(inProvisionData: data),
              let groups = entitlements["keychain-access-groups"] as? [String] else { return [] }
        return groups
    }

    /// `TEAMID.*` in a profile means the shared item should live at `TEAMID.tapbook.shared`.
    static func keychainCandidates(accessGroups: [String], teamPrefix: String?) -> [String] {
        var candidates: [String] = []
        for entry in accessGroups where entry.hasSuffix(".*") {
            let team = String(entry.dropLast(2))
            if isTeamID(team) {
                candidates.append("\(team).tapbook.shared")
            }
        }
        if let teamPrefix, isTeamID(teamPrefix) {
            candidates.append("\(teamPrefix).tapbook.shared")
        }
        return uniqueGroupIDs(candidates)
    }

    static func teamPrefix(inProvisionData data: Data) -> String? {
        guard let plist = propertyList(inProvisionData: data) else { return nil }
        if let prefixes = plist["ApplicationIdentifierPrefix"] as? [String],
           let prefix = prefixes.first, isTeamID(prefix) {
            return prefix
        }
        if let teams = plist["TeamIdentifier"] as? [String],
           let prefix = teams.first, isTeamID(prefix) {
            return prefix
        }
        if let entitlements = plist["Entitlements"] as? [String: Any],
           let appID = entitlements["application-identifier"] as? String,
           let dot = appID.firstIndex(of: ".") {
            let prefix = String(appID[..<dot])
            if isTeamID(prefix) { return prefix }
        }
        return nil
    }

    static func isTeamID(_ value: String) -> Bool {
        value.count == 10 && value.allSatisfy { $0.isLetter || $0.isNumber }
    }

    private static func entitlements(inProvisionData data: Data) -> [String: Any]? {
        propertyList(inProvisionData: data)?["Entitlements"] as? [String: Any]
    }

    private static func propertyList(inProvisionData data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)) else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        return try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil) as? [String: Any]
    }
}

enum StoreLocation {
    /// Tests substitute group containers. Production leaves this nil.
    static var groupDirectoryOverride: ((String) -> URL?)?

    static func resolve(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        localDirectory: URL? = nil
    ) -> ResolvedStore {
        for id in SharedContainer.candidateGroupIDs(bundle: bundle) {
            let container: URL?
            if let groupDirectoryOverride {
                container = groupDirectoryOverride(id)
            } else {
                container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: id)
            }
            guard let container else { continue }
            let directory = container.appendingPathComponent("Library/Tapbook", isDirectory: true)
            if prepare(directory, fileManager: fileManager) {
                return ResolvedStore(mode: .appGroup, directory: directory, groupID: id)
            }
        }
        let local = localDirectory ?? sandboxDirectory(fileManager: fileManager)
        _ = prepare(local, fileManager: fileManager)
        return ResolvedStore(mode: .local, directory: local, groupID: nil)
    }

    static func sandboxDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tapbook", isDirectory: true)
    }

    @discardableResult
    static func prepare(_ directory: URL, fileManager: FileManager) -> Bool {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let probe = directory.appendingPathComponent(".write-probe")
            try Data("ok".utf8).write(to: probe, options: .atomic)
            try? fileManager.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }
}
