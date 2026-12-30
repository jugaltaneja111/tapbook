import Foundation
import Observation
import Security

/// The Supabase project this build talks to. Both values come from the build (GitHub secrets);
/// a build without them has no cloud sync and behaves like an offline TapBook.
struct CloudConfig: Equatable {
    var url: URL
    var key: String

    static let current: CloudConfig? = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let text = (info["TapbookCloudURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let key = (info["TapbookCloudKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty, !key.hasPrefix("$("),
              let url = URL(string: text), url.scheme == "https", url.host != nil else { return nil }
        return CloudConfig(url: url, key: key)
    }()
}

/// A signed-in Supabase session. Kept in this app's keychain; a re-sign can lose it, and then
/// TapBook just asks for an email code again.
struct CloudSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Double
    var userID: String
    var email: String

    private static let service = "app.tapbook.cloud"
    private static let account = "session"

    static func load() -> CloudSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(CloudSession.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.delete()
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            // Shortcuts can log an expense while the phone is locked, after the first unlock.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum CloudError: Error, LocalizedError, Equatable {
    case notConfigured
    case signedOut
    case server(Int, String)
    case network
    case unreadable

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Cloud sync isn't set up in this build."
        case .signedOut: return "Sign in again to keep syncing."
        case let .server(status, message):
            if status == 429, message.isEmpty { return "Too many requests. Wait a few minutes, then try again." }
            return message.isEmpty ? "The cloud answered with error \(status)." : message
        case .network:
            return "Couldn't reach the cloud. Changes wait on this iPhone and sync later. If this lasts, check that the Supabase project isn't paused."
        case .unreadable: return "The cloud sent something TapBook couldn't read."
        }
    }
}

/// Supabase's Auth and REST endpoints over URLSession, with no extra packages.
struct CloudClient {
    var config: CloudConfig
    var session: URLSession = .shared

    func send(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Any? = nil,
              token: String? = nil, prefer: String? = nil) async throws -> Data {
        guard var components = URLComponents(url: config.url.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw CloudError.notConfigured
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw CloudError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(config.key, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw CloudError.network
        }
        guard let http = response as? HTTPURLResponse else { throw CloudError.network }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode >= 500 { throw CloudError.network }
            throw CloudError.server(http.statusCode, Self.message(in: data))
        }
        return data
    }

    private static func message(in data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        let firstMessage = ["msg", "message", "error_description", "error"].lazy
            .compactMap { object[$0] as? String }.first { !$0.isEmpty }
        if let text = SignInMessage.text(for: object["error_code"] as? String, message: firstMessage) { return text }
        for key in ["msg", "message", "error_description", "error"] {
            if let text = object[key] as? String, !text.isEmpty { return text }
        }
        return ""
    }

    // MARK: Auth

    func sendCode(to email: String) async throws {
        // Only existing accounts get a code. A typed email that has no account is refused with no
        // mail sent, instead of becoming a new account whose code bounces.
        _ = try await send("auth/v1/otp", method: "POST", body: ["email": email, "create_user": false])
    }

    func verify(email: String, code: String) async throws -> CloudSession {
        let data = try await send("auth/v1/verify", method: "POST", body: ["type": "email", "email": email, "token": code])
        return try Self.session(from: data, fallbackEmail: email)
    }

    func refresh(_ old: CloudSession) async throws -> CloudSession {
        let data = try await send("auth/v1/token", method: "POST",
                                  query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                                  body: ["refresh_token": old.refreshToken])
        return try Self.session(from: data, fallbackEmail: old.email)
    }

    func signOut(_ session: CloudSession) async {
        _ = try? await send("auth/v1/logout", method: "POST", token: session.accessToken)
    }

    static func session(from data: Data, fallbackEmail: String) throws -> CloudSession {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = object["access_token"] as? String,
              let refresh = object["refresh_token"] as? String,
              let user = object["user"] as? [String: Any],
              let id = user["id"] as? String else { throw CloudError.unreadable }
        let lifetime = (object["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return CloudSession(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().timeIntervalSince1970 + lifetime,
            userID: id,
            email: user["email"] as? String ?? fallbackEmail
        )
    }

    // MARK: Rows

    func upsert(_ entity: SyncEntity, rows: [CloudRow], token: String) async throws {
        guard !rows.isEmpty else { return }
        let conflict = entity == .settings ? "user_id" : "user_id,id"
        _ = try await send("rest/v1/\(entity.rawValue)", method: "POST",
                           query: [URLQueryItem(name: "on_conflict", value: conflict)],
                           body: rows, token: token,
                           prefer: "resolution=merge-duplicates,return=minimal")
    }

    func rows(_ entity: SyncEntity, after revision: Int64, limit: Int, token: String) async throws -> [CloudRow] {
        let data = try await send("rest/v1/\(entity.rawValue)", query: [
            URLQueryItem(name: "select", value: ExpenseStore.cloudSelect[entity]),
            URLQueryItem(name: "server_rev", value: "gt.\(revision)"),
            URLQueryItem(name: "order", value: "server_rev.asc"),
            URLQueryItem(name: "limit", value: String(limit))
        ], token: token)
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [CloudRow] else { throw CloudError.unreadable }
        return rows
    }

    func hasAnyRows(token: String) async throws -> Bool {
        for entity in [SyncEntity.wallets, .transactions] {
            let data = try await send("rest/v1/\(entity.rawValue)", query: [
                URLQueryItem(name: "select", value: "id"),
                URLQueryItem(name: "limit", value: "1")
            ], token: token)
            if let rows = try? JSONSerialization.jsonObject(with: data) as? [CloudRow], !rows.isEmpty { return true }
        }
        return false
    }
}

/// Runs sync passes: send this device's changes, then read what changed elsewhere.
@MainActor
@Observable
final class CloudSync {
    static let shared = CloudSync()

    enum Phase: Equatable {
        case signedOut
        case codeSent(String)
        case choosingFirstSync
        case ready
    }

    private(set) var phase: Phase
    private(set) var email: String?
    private(set) var isWorking = false
    private(set) var lastSynced: Date?
    private(set) var problem: String?
    /// The account stopped accepting this device, so syncing waits for a new sign-in.
    private(set) var needsSignIn = false
    /// The code waiting to be entered, with when it was sent.
    private(set) var pending: PendingSignIn?

    @ObservationIgnored private var session: CloudSession?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var soon: Task<Void, Never>?
    private let config = CloudConfig.current

    var isConfigured: Bool { config != nil }

    private static let pageSize = 1000
    private static let pushBatch = 500

    private init() {
        session = config == nil ? nil : CloudSession.load()
        email = session?.email
        phase = session == nil ? .signedOut : .ready
        // An earlier test build kept an unfinished sign-in here.
        for key in ["cloud.pendingEmail", "cloud.pendingSentAt"] { UserDefaults.standard.removeObject(forKey: key) }
        if session == nil { UserDefaults.standard.removeObject(forKey: Self.lastEmailKey) }
    }

    private var client: CloudClient? { config.map { CloudClient(config: $0) } }

    // MARK: Sign-in

    enum CodeResult {
        case accepted
        /// The code is wrong or used up, so it has to be entered again.
        case rejected
        /// The code may still be good, for example when the phone is offline.
        case notChecked
    }

    private static let lastEmailKey = "cloud.lastEmail"

    /// The account that was signed in, to fill in the email step when it has to sign in again.
    var lastEmail: String { UserDefaults.standard.string(forKey: Self.lastEmailKey) ?? "" }

    @discardableResult
    func sendCode(to address: String) async -> Bool {
        guard !isWorking else { return false }
        let trimmed = SignInEmail.clean(address)
        guard let client else { problem = CloudError.notConfigured.localizedDescription; return false }
        guard SignInEmail.looksValid(trimmed) else { problem = "Enter your full email address."; return false }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        do {
            try await client.sendCode(to: trimmed)
            pending = PendingSignIn(email: trimmed, sentAt: Date())
            phase = .codeSent(trimmed)
            return true
        } catch {
            problem = Self.signInProblem(error)
            return false
        }
    }

    /// Signs in with the emailed code. The first sync starts right after and shows as `isWorking`.
    func verify(code: String) async -> CodeResult {
        guard !isWorking, case let .codeSent(address) = phase, let client else { return .notChecked }
        guard code.count >= SignInCode.minimum else { problem = "Enter the whole code from the email."; return .notChecked }
        isWorking = true
        problem = nil
        do {
            let fresh = try await client.verify(email: address, code: code)
            fresh.save()
            session = fresh
            email = fresh.email
            UserDefaults.standard.set(fresh.email, forKey: Self.lastEmailKey)
            pending = nil
            needsSignIn = false
            lastSynced = nil
            phase = .ready
            isWorking = false
            Task { await syncNow() }
            return .accepted
        } catch {
            isWorking = false
            problem = Self.signInProblem(error)
            if case CloudError.server(let status, _) = error, status != 429 { return .rejected }
            return .notChecked
        }
    }

    func startOver() {
        pending = nil
        phase = .signedOut
        problem = nil
    }

    func clearProblem() {
        problem = nil
    }

    private static func signInProblem(_ error: Error) -> String {
        if case CloudError.network = error { return "Couldn't reach the cloud. Check your connection and try again." }
        return error.localizedDescription
    }

    /// Stops syncing. Everything stays on this device.
    func signOut() async {
        if let session, let client { await client.signOut(session) }
        CloudSession.delete()
        UserDefaults.standard.removeObject(forKey: Self.lastEmailKey)
        session = nil
        email = nil
        lastSynced = nil
        problem = nil
        needsSignIn = false
        phase = .signedOut
    }

    // MARK: First sync on this device

    enum FirstSyncChoice {
        case merge
        case useCloud
    }

    func choose(_ choice: FirstSyncChoice) async {
        guard let session, let store = try? StoreHub.openShared() else { return }
        do {
            try Self.writeSafetyBackup(store)
            switch choice {
            case .merge:
                // Both copies stay. The account's settings win, because this device's are only one of two.
                try store.listEverythingForCloud(includeSettings: false)
                try store.resetCloudCursors()
                try store.setSyncValue("replacing", nil)
            case .useCloud:
                try store.clearAllSyncChanges()
                try store.resetCloudCursors()
                try store.setSyncValue("replacing", "1")
            }
            try store.setSyncValue("prefsReady", nil)
            try store.setSyncValue("user", session.userID)
            phase = .ready
            await syncNow()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Saved in TapBook's Documents folder, which the Files app shows under On My iPhone.
    private static func writeSafetyBackup(_ store: ExpenseStore) throws {
        let data = try PortablePreferences.backup(store)
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let stamp = Int(Date().timeIntervalSince1970)
        _ = try ExportFiles.write(data: data, name: "TapBook before cloud sync \(stamp).tapbook", directory: folder)
    }

    // MARK: Passes

    /// A pass a few seconds from now, so a burst of edits goes up together.
    func syncSoon(after seconds: Double = 3) {
        guard session != nil, phase == .ready else { return }
        soon?.cancel()
        soon = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    /// Called after a local change. Only schedules a pass when there is something to send.
    func noteLocalChange() {
        guard session != nil, phase == .ready,
              let store = try? StoreHub.openShared(),
              let pending = try? store.pendingSyncChanges(limit: 1), !pending.isEmpty else { return }
        syncSoon()
    }

    func syncNow() async {
        guard config != nil, session != nil, phase == .ready else { return }
        if isWorking { again = true; return }
        isWorking = true
        defer { isWorking = false }
        repeat {
            again = false
            do {
                try await runPass()
                // Signed out meanwhile, or waiting for a choice: nothing was synced.
                guard phase == .ready else { return }
                problem = nil
                lastSynced = Date()
            } catch CloudError.signedOut {
                CloudSession.delete()
                session = nil
                needsSignIn = true
                phase = .signedOut
                problem = CloudError.signedOut.localizedDescription
                return
            } catch {
                problem = error.localizedDescription
                return
            }
        } while again
    }

    private func validToken() async throws -> String {
        guard var current = session, let client else { throw CloudError.signedOut }
        if current.expiresAt - 60 < Date().timeIntervalSince1970 {
            do {
                current = try await client.refresh(current)
            } catch CloudError.server(let status, _) where status == 400 || status == 401 || status == 403 {
                throw CloudError.signedOut
            }
            current.save()
            session = current
        }
        return current.accessToken
    }

    private func runPass() async throws {
        guard let client, let session else { throw CloudError.signedOut }
        let store = try StoreHub.openShared()
        var token = try await validToken()

        if store.syncValue("user") != session.userID {
            let cloudHasData = try await client.hasAnyRows(token: token)
            let situation: FirstSyncSituation
            if !cloudHasData {
                situation = .cloudEmpty
            } else if try store.isBlankForCloud() {
                situation = .deviceBlank
            } else {
                situation = .bothHaveData
            }
            switch situation {
            case .cloudEmpty:
                try store.listEverythingForCloud(includeSettings: true)
                try store.resetCloudCursors()
                try store.setSyncValue("replacing", nil)
                try store.setSyncValue("prefsReady", nil)
            case .deviceBlank:
                try store.clearAllSyncChanges()
                try store.resetCloudCursors()
                try store.setSyncValue("replacing", "1")
                try store.setSyncValue("prefsReady", nil)
            case .bothHaveData:
                phase = .choosingFirstSync
                return
            }
            try store.setSyncValue("user", session.userID)
        }

        // Limits and templates live outside the database, so note them before the push. A device
        // that has not yet read the account's copy waits, so it can't replace it with its own.
        let preferencesReady = store.syncValue("prefsReady") == "1"
        if preferencesReady, let local = try? SyncedPreferences.capture().canonicalJSON() {
            try store.notePreferences(local)
        }

        // Push: wallets and categories before the expenses that use them.
        var batches = 0
        while batches < 40 {
            let changes = try store.pendingSyncChanges(limit: Self.pushBatch)
            guard !changes.isEmpty else { break }
            let rows = try store.cloudRows(for: changes)
            for entity in [SyncEntity.wallets, .categories, .transactions, .settings] {
                guard var list = rows[entity], !list.isEmpty else { continue }
                for index in list.indices { list[index]["user_id"] = session.userID }
                do {
                    try await client.upsert(entity, rows: list, token: token)
                } catch CloudError.server(let status, _) where status == 401 {
                    self.session?.expiresAt = 0
                    token = try await validToken()
                    try await client.upsert(entity, rows: list, token: token)
                }
            }
            try store.clearSyncChanges(changes)
            batches += 1
            if changes.count < Self.pushBatch { break }
        }

        // Pull: everything after the last revision this device has, per table.
        let replacing = store.syncValue("replacing") == "1"
        var pulledAny = false
        for entity in ExpenseStore.cloudOrder {
            var cursor = replacing ? 0 : store.cloudCursor(entity)
            var seen = Set<String>()
            while true {
                let page = try await client.rows(entity, after: cursor, limit: Self.pageSize, token: token)
                if page.isEmpty { break }
                let ids = try store.applyCloudRows(entity, rows: page)
                seen.formUnion(ids)
                pulledAny = true
                guard let highest = ExpenseStore.highestRevision(in: page), highest > cursor else { break }
                cursor = highest
                try store.setCloudCursor(entity, cursor)
                if page.count < Self.pageSize { break }
            }
            if replacing { try store.hideRowsMissingFromCloud(entity, keeping: seen) }
        }
        if replacing { try store.setSyncValue("replacing", nil) }
        if pulledAny || replacing { try store.tidyAfterCloudPull() }
        try reconcilePreferences(store, ready: preferencesReady)
    }

    /// After a pull: bring the account's limits and templates to this device. The first time, both
    /// copies are combined, the account's winning where they overlap, and the result is sent back.
    private func reconcilePreferences(_ store: ExpenseStore, ready: Bool) throws {
        guard let local = try? SyncedPreferences.capture(), let localJSON = try? local.canonicalJSON() else { return }
        let cloudJSON = store.syncValue("preferences")
        let cloud = cloudJSON.flatMap { try? SyncedPreferences(json: $0) }
        if !ready {
            let combined = cloud.map { local.merged(over: $0) } ?? local
            let combinedJSON = try combined.canonicalJSON()
            if combinedJSON != localJSON { try combined.apply() }
            if try store.notePreferences(combinedJSON) { again = true }
            try store.setSyncValue("prefsReady", "1")
        } else if let cloud, let cloudJSON, cloudJSON != localJSON {
            try cloud.apply()
        }
    }

    /// A limit or template changed on this device: sync soon if it differs from the noted copy.
    func preferencesMayHaveChanged() {
        guard session != nil, phase == .ready,
              let store = try? StoreHub.openShared(), store.syncValue("prefsReady") == "1",
              let local = try? SyncedPreferences.capture().canonicalJSON(),
              local != store.syncValue("preferences") else { return }
        syncSoon()
    }
}
