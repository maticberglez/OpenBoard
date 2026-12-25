import Foundation
import CryptoKit
#if !MOBILE && !SYNC_TEST
import OpenBoardCore
#endif

// One encrypted workspace per pairing.
nonisolated struct SyncProfile: Codable, Sendable {
    let endpoint: URL
    let token: String
    let key: Data
    let workspace: UUID

    static func decode(_ encoded: String) throws -> Self {
        guard let data = Data(base64Encoded: encoded) else { throw URLError(.badURL) }
        let profile = try JSONDecoder().decode(Self.self, from: data)
        guard profile.key.count == 32, profile.token.count >= 40,
              profile.endpoint.scheme == "https" || profile.endpoint.host == "127.0.0.1"
        else { throw URLError(.badURL) }
        return profile
    }
}

private final class NoSyncRedirects: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// One map per space. Empty selections are explicit so clearing a filter propagates.
// A missing space is local to the other device (e.g. archived) and must survive.
nonisolated struct BoardViews: Codable, Equatable, Sendable {
    typealias Fields = [String: [String]]
    var spaces: [String: Fields] = [:]

    func merging(_ local: Self, since base: Self?) -> Self {
        var result = self
        for (id, fields) in local.spaces {
            for (key, value) in fields {
                let previous = base?.spaces[id]?[key]
                if previous == value { continue }
                if previous == nil, result.spaces[id]?[key] != nil, value.isEmpty { continue }
                result.spaces[id, default: [:]][key] = value
            }
        }
        return result
    }
}

actor BoardSync {
    nonisolated struct Checkpoint: Codable, Sendable {
        let tag: String
        let snapshot: String
        var views: BoardViews? = nil
    }

    nonisolated struct Conflict: Equatable, Sendable {
        let tag: String
        let digest: Data
        let independentFields: Bool
    }

    private let profile: SyncProfile
    private let db: ProjectStore
    private let stateFile: URL
    private let directory: URL
    private let publisher: Bool
    private let session: URLSession
    private var checkpoint: Checkpoint?
    var views: BoardViews? { checkpoint?.views }
    private var version: Int64?
    private var local: String?
    private var busy = false
    private(set) var conflict: Conflict?
    private(set) var lastUpload = 0
    nonisolated struct Usage: Equatable, Sendable {
        let bytes: Int
        let payload: Int
        let changes: Int
        let growth: Int
        static let capacity = 1_000_000_000
        var due: Bool { changes >= 128 || growth >= 16 * 1024 * 1024 }
    }
    private(set) var usage: Usage?
    private var retryCleanup = Date.distantPast
    private(set) var cleanupPending = false
    private static let pageSize = 1024 * 1024

    enum Outcome: Equatable { case current, received, sent, conflict, retry }

    init(profile: SyncProfile, path: String, publisher: Bool) throws {
        self.profile = profile
        self.publisher = publisher
        db = try ProjectStore.open(path: path)
        stateFile = URL(fileURLWithPath: path + ".revision")
        directory = URL(fileURLWithPath: path + ".backups", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        if FileManager.default.fileExists(atPath: stateFile.path) {
            let bytes = try Self.open(Data(contentsOf: stateFile), profile, "checkpoint")
            checkpoint = try JSONDecoder().decode(Checkpoint.self, from: bytes)
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config, delegate: NoSyncRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    private static func context(_ profile: SyncProfile, _ purpose: String) -> Data {
        Data(("OpenBoard/2/" + profile.workspace.uuidString + "/" + purpose).utf8)
    }

    private func seal(_ data: Data, _ purpose: String) throws -> Data {
        let compressed = try (data as NSData).compressed(using: .lzfse) as Data
        guard let result = try AES.GCM.seal(compressed, using: SymmetricKey(data: profile.key),
            authenticating: Self.context(profile, purpose)).combined else { throw URLError(.cannotCreateFile) }
        return result
    }

    private static func open(_ data: Data, _ profile: SyncProfile, _ purpose: String) throws -> Data {
        let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: profile.key),
                                     authenticating: context(profile, purpose))
        return try (bytes as NSData).decompressed(using: .lzfse) as Data
    }

    private func remember(_ tag: String, _ snapshot: String, _ views: BoardViews?) throws {
        let next = Checkpoint(tag: tag, snapshot: snapshot, views: views)
        try seal(JSONEncoder().encode(next), "checkpoint").write(to: stateFile, options: .atomic)
        checkpoint = next
        conflict = nil
    }

    func backups() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "sealed" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func backup(_ snapshot: String) throws {
        let name = String(Int64(Date().timeIntervalSince1970 * 1000)) + "-" + UUID().uuidString + ".sealed"
        try seal(Data(snapshot.utf8), "backup").write(to: directory.appendingPathComponent(name), options: .atomic)
        for file in try backups().dropFirst(10) { try FileManager.default.removeItem(at: file) }
    }

    func restore(_ file: URL) throws {
        guard !busy, conflict == nil, try backups().contains(file) else { throw URLError(.resourceUnavailable) }
        let bytes = try Self.open(Data(contentsOf: file), profile, "backup")
        let current = try db.syncSnapshot()
        try backup(current)
        guard let snapshot = String(data: bytes, encoding: .utf8),
              try db.syncApply(expected: current, incoming: snapshot) else { throw URLError(.cannotWriteToFile) }
        version = nil
    }

    private func request(_ method: String) -> URLRequest {
        var request = URLRequest(url: profile.endpoint)
        request.httpMethod = method
        request.setValue("Bearer " + profile.token, forHTTPHeaderField: "Authorization")
        return request
    }

    private func exchange(_ request: URLRequest) async throws -> (Data, Int, String?, Int?) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        func number(_ name: String) -> Int? { response.value(forHTTPHeaderField: "X-OB-" + name).flatMap(Int.init) }
        if let bytes = number("Storage"), let payload = number("Bytes"),
           let changes = number("Changes"), let growth = number("Growth") {
            usage = Usage(bytes: bytes, payload: payload, changes: changes, growth: growth)
        }
        return (data, response.statusCode, response.value(forHTTPHeaderField: "ETag"), number("Pages"))
    }

    // A complete, independently authenticated root for new or long-offline clients.
    // Keep the original local checkpoint as the common ancestor for the normal merge.
    private func readRoot(first: Data, pages: Int, tag: String) async throws -> Checkpoint {
        guard (1...1024).contains(pages) else { throw URLError(.badServerResponse) }
        var data = first
        for index in 1..<pages {
            try Task.checkCancellation()
            var get = request("GET")
            get.setValue(tag, forHTTPHeaderField: "If-Match")
            get.setValue(String(index), forHTTPHeaderField: "X-OB-Part")
            let (page, code, version, count) = try await exchange(get)
            guard code == 200, version == tag, count == pages else { throw URLError(.badServerResponse) }
            data.append(page)
        }
        let bytes = try Self.open(data, profile, "root/" + tag)
        let root = try JSONDecoder().decode(Checkpoint.self, from: bytes)
        guard root.tag == tag else { throw URLError(.cannotDecodeContentData) }
        return root
    }

    private func compact(_ current: Checkpoint, usage: Usage) async throws {
        let plain = try JSONEncoder().encode(current)
        let context = "root/" + current.tag
        let sealed = try seal(plain, context)
        guard sealed.count < usage.payload else { return }
        guard try Self.open(sealed, profile, context) == plain else { throw URLError(.cannotDecodeContentData) }
        let count = (sealed.count + Self.pageSize - 1) / Self.pageSize
        let upload = UUID().uuidString
        func operation(_ method: String) -> URLRequest {
            var req = request(method)
            req.setValue(current.tag, forHTTPHeaderField: "If-Match")
            req.setValue(upload, forHTTPHeaderField: "X-OB-Upload")
            req.setValue(String(count), forHTTPHeaderField: "X-OB-Pages")
            return req
        }
        for index in 0..<count {
            try Task.checkCancellation()
            let offset = index * Self.pageSize
            let page = sealed.subdata(in: offset..<min(sealed.count, offset + Self.pageSize))
            var stage = operation("PATCH")
            stage.setValue(String(index), forHTTPHeaderField: "X-OB-Part")
            stage.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            stage.httpBody = page
            let (stored, code, _, _) = try await exchange(stage)
            guard code == 200, stored == page else { throw URLError(.cannotWriteToFile) }
        }
        try Task.checkCancellation()
        try backup(current.snapshot)
        let (_, code, tag, _) = try await exchange(operation("POST"))
        guard code == 204, tag == current.tag else { throw URLError(.cannotWriteToFile) }
        self.usage = nil // The next poll measures database pages after reclamation.
    }

    private func maintain() async {
        guard let usage, let checkpoint else { return }
        guard usage.due else { cleanupPending = false; return }
        guard Date() >= retryCleanup else { return }
        retryCleanup = Date().addingTimeInterval(3600)
        do {
            try await compact(checkpoint, usage: usage)
            cleanupPending = false
        } catch {
            // Maintenance must never block edits or turn a successful sync into a conflict.
            cleanupPending = true
            retryCleanup = Date().addingTimeInterval(300)
        }
    }

    // A view-only revision never passes through the task importer or rotates task backups.
    private static let viewHeader = Data("OpenBoard/views/1\n".utf8)

    func step(preferLocal: Bool? = nil, downloadOnly: Bool = false, preferences: BoardViews? = nil) async throws -> Outcome {
        guard !busy else { return .retry }
        busy = true
        defer { busy = false }
        let current = try db.dataVersion()
        if version != current {
            local = try db.syncSnapshot()
            version = current
        }
        guard let local else { throw URLError(.cannotDecodeContentData) }
        var remote = checkpoint
        // Resume at the last durable parent. Never treat a missing head as a reset.
        while true {
            try Task.checkCancellation()
            var poll = request("GET")
            poll.setValue(remote?.tag, forHTTPHeaderField: "If-None-Match")
            poll.setValue("1", forHTTPHeaderField: "X-OB-Recover")
            let (body, status, tag, pages) = try await exchange(poll)
            if status == 204 && remote == nil && publisher { break }
            if status == 304, let tag, tag == remote?.tag { break }
            guard status == 200, let tag, tag != remote?.tag else { throw URLError(.badServerResponse) }
            if let pages {
                remote = try await readRoot(first: body, pages: pages, tag: tag)
                continue
            }
            let bytes = try Self.open(body, profile, remote?.tag ?? "initial")
            if let parent = remote, bytes.starts(with: Self.viewHeader) {
                let views = try JSONDecoder().decode(BoardViews.self, from: bytes.dropFirst(Self.viewHeader.count))
                remote = Checkpoint(tag: tag, snapshot: parent.snapshot, views: views)
                continue
            }
            guard let change = String(data: bytes, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
            let snapshot = try remote.map { try syncPatched(base: $0.snapshot, delta: change) } ?? change
            remote = Checkpoint(tag: tag, snapshot: snapshot, views: remote?.views)
        }
        try Task.checkCancellation()
        if let remote, remote.tag != checkpoint?.tag {
            if local == remote.snapshot || remote.snapshot == checkpoint?.snapshot {
                let changed = remote.views != views
                try remember(remote.tag, remote.snapshot, remote.views)
                return changed || local != remote.snapshot ? .received : .current
            }
            let empty = try checkpoint == nil && !publisher && db.projects(includeArchived: true).isEmpty
            var incoming = remote.snapshot
            if !empty && local != checkpoint?.snapshot {
                let digest = Data(SHA256.hash(data: Data(local.utf8)))
                let confirmed = conflict?.tag == remote.tag && conflict?.digest == digest ? preferLocal : nil
                let merged = try checkpoint.flatMap {
                    try syncMerged(base: $0.snapshot, local: local, remote: remote.snapshot, preferLocal: confirmed)
                }
                if let merged { incoming = merged }
                else if let confirmed, conflict?.independentFields == false {
                    incoming = confirmed ? local : remote.snapshot
                } else {
                    if conflict?.tag != remote.tag || conflict?.digest != digest {
                        try backup(local)
                        try backup(remote.snapshot)
                    }
                    conflict = Conflict(tag: remote.tag, digest: digest,
                                        independentFields: checkpoint != nil && confirmed == nil)
                    return .conflict
                }
            }
            if !empty { try backup(local) }
            guard try db.syncApply(expected: local, incoming: incoming) else { return .retry }
            version = nil
            try remember(remote.tag, remote.snapshot, remote.views)
            return .received
        }
        let viewsOnly = local == checkpoint?.snapshot
        let nextViews = viewsOnly ? preferences ?? views : views
        if viewsOnly && views == nextViews {
            if !downloadOnly { await maintain() }
            return .current
        }
        guard !downloadOnly else { throw URLError(.cannotWriteToFile) }
        let payload: Data
        if viewsOnly, let nextViews {
            payload = try Self.viewHeader + JSONEncoder().encode(nextViews)
        } else {
            let change = try checkpoint.map { try syncDelta(base: $0.snapshot, next: local) } ?? local
            payload = Data(change.utf8)
        }
        let bytes = try seal(payload, checkpoint?.tag ?? "initial")
        guard bytes.count <= 24 * 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
        var put = request("PUT")
        if let checkpoint { put.setValue(checkpoint.tag, forHTTPHeaderField: "If-Match") }
        else { put.setValue("*", forHTTPHeaderField: "If-None-Match") }
        put.httpBody = bytes
        put.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, code, updated, _) = try await exchange(put)
        if code == 412 { return .retry }
        guard code == 200, let updated else { throw URLError(.badServerResponse) }
        lastUpload = bytes.count
        if !viewsOnly { try backup(checkpoint?.snapshot ?? local) }
        try remember(updated, local, nextViews)
        return .sent
    }
}

#if !SYNC_TEST
import SwiftUI
import Security

// Mark local task insertions/removals and incoming sync updates so
// toolbars, navigation and editing controls never inherit the card animation.
private struct AnimateTaskChanges: TransactionKey {
    static let defaultValue = false
}

extension Transaction {
    var animateTaskChanges: Bool {
        get { self[AnimateTaskChanges.self] }
        set { self[AnimateTaskChanges.self] = newValue }
    }
}

struct TaskCardMotion: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Keep the moving card inside the gap made by the neighbouring rows.
    private struct Reveal: Shape {
        var fraction: CGFloat
        var animatableData: CGFloat {
            get { fraction }
            set { fraction = newValue }
        }
        func path(in rect: CGRect) -> Path {
            var visible = rect
            visible.size.height *= min(1, max(0, fraction))
            return Path(visible)
        }
    }

    private struct Crop: ViewModifier {
        let fraction: CGFloat
        func body(content: Content) -> some View {
            content.clipShape(Reveal(fraction: fraction))
        }
    }

    static var transition: AnyTransition {
        let reveal = AnyTransition.modifier(active: Crop(fraction: 0), identity: Crop(fraction: 1))
        return .asymmetric(insertion: .scale(scale: 0.94, anchor: .top),
                           removal: .scale(scale: 0.96, anchor: .top))
            .combined(with: .opacity).combined(with: reveal)
    }

    func body(content: Content) -> some View {
        content.transaction { transaction in
            guard transaction.animateTaskChanges else { return }
            transaction.animation = reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.12)
        }
    }
}

extension SyncProfile {
    #if os(macOS)
    static var dedicated: Bool { Bundle.main.bundleIdentifier == "org.openboard.syncpreview" }
    #else
    static var dedicated: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true }
    #endif

    #if !MOBILE
    static let liveStore = URL.applicationSupportDirectory.appendingPathComponent("OpenBoard/Live/OpenBoard.sqlite")
    static var live: Bool {
        !dedicated && ProcessInfo.processInfo.environment["APP_STORE"] == nil &&
        FileManager.default.fileExists(atPath: liveStore.path)
    }
    #endif

    // Keep the Mac Keychain identity used when this workspace was provisioned.
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "OpenBoard Sync Preview",
            kSecAttrAccount as String: "preview-v2"
        ]
    }
    @MainActor private static var pairing: (SyncProfile?, Bool) = {
        #if !MOBILE
        guard dedicated || live else { return (nil, false) }
        #elseif os(macOS)
        return (nil, false)
        #endif
        #if !MOBILE || os(iOS)
        let read = query.merging([kSecReturnData as String: true]) { _, new in new }
        if dedicated, let encoded = ProcessInfo.processInfo.environment["OPENBOARD_PREVIEW"],
           let profile = try? decode(encoded), profile.endpoint.path == "/v2/board" {
            let bytes = Data(encoded.utf8)
            var values: [String: Any] = [kSecValueData as String: bytes]
            #if os(iOS)
            values[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            var result = SecItemAdd(query.merging(values) { _, value in value } as CFDictionary, nil)
            if result == errSecDuplicateItem {
                result = SecItemUpdate(query as CFDictionary, values as CFDictionary)
            }
            var stored: CFTypeRef?
            let saved = result == errSecSuccess && SecItemCopyMatching(read as CFDictionary, &stored) == errSecSuccess
                && (stored as? Data) == bytes
            return (profile, saved)
        }
        var result: CFTypeRef?
        guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess,
              let bytes = result as? Data, let encoded = String(data: bytes, encoding: .utf8),
              let profile = try? decode(encoded), profile.endpoint.path == "/v2/board" else { return (nil, false) }
        return (profile, true)
        #endif
    }()

    #if os(iOS)
    @MainActor static func connect(_ code: String) async throws {
        guard !dedicated, preview == nil, code.hasPrefix("OB2:") else { throw URLError(.badURL) }
        let encoded = String(code.dropFirst(4))
        let profile = try decode(encoded)
        guard profile.endpoint.scheme == "https", profile.endpoint.host != nil,
              profile.endpoint.user == nil, profile.endpoint.password == nil, profile.endpoint.path == "/v2/board"
        else { throw URLError(.badURL) }
        let directory = URL.applicationSupportDirectory.appendingPathComponent("Sync-" + profile.workspace.uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("mobile.sqlite").path
        let receiver = try BoardSync(profile: profile, path: path, publisher: false)
        let outcome = try await receiver.step(downloadOnly: true)
        guard outcome == .received || outcome == .current else { throw URLError(.cannotDecodeContentData) }
        if let views = await receiver.views, let defaults = UserDefaults(suiteName: "Preview-" + profile.workspace.uuidString) {
            ViewPreferences(defaults: defaults, spaces: { [] }).apply(views, previous: BoardViews())
        }
        let bytes = Data(encoded.utf8)
        let values = query.merging([kSecValueData as String: bytes,
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { _, new in new }
        let result = SecItemAdd(values as CFDictionary, nil)
        guard result == errSecSuccess else { throw URLError(.cannotCreateFile) }
        pairing = (profile, true)
    }
    #endif
    @MainActor static var preview: SyncProfile? { pairing.0 }
    @MainActor static var paired: Bool { pairing.1 }
}

// Translate the two native defaults formats. Never send navigation, credentials,
// device-specific settings or the rest of the defaults domain.
@MainActor
private struct ViewPreferences {
    let defaults: UserDefaults
    let spaces: () -> [String]

    func read() -> BoardViews {
        var result = BoardViews()
        for id in spaces() {
            #if MOBILE
            let saved = defaults.dictionary(forKey: "board." + id) ?? [:]
            let sort = saved["sort"] as? String
            let list = saved["view"] as? String == "list"
            #else
            let saved = defaults.dictionary(forKey: SettingKey.boardFilters(forProject: id)) ?? [:]
            let sort = defaults.string(forKey: SettingKey.boardSort(forProject: id))
            let list = (defaults.string(forKey: "boardLayout." + id) ?? defaults.string(forKey: SettingKey.workLayout)) == "list"
            #endif
            var fields: BoardViews.Fields = [:]
            for key in ["module", "type", "label"] {
                let values = saved[key + "s"] as? [String] ?? (saved[key] as? String).map { [$0] } ?? []
                fields[key + "s"] = values.sorted()
            }
            let legacy = Priority.all.filter { $0.title == saved["priority"] as? String }.map(String.init(describing:))
            fields["priorities"] = (saved["priorities"] as? [String] ?? legacy).sorted()
            fields["sort"] = sort.flatMap { $0 == "manual" ? nil : [$0] } ?? []
            fields["due"] = (saved["due"] as? String).flatMap { $0 == "any" ? nil : [$0] } ?? []
            fields["hideDone"] = saved["hideDone"] as? String == "true" ? ["true"] : []
            fields["list"] = list ? ["list"] : []
            result.spaces[id] = fields
        }
        return result
    }

    func apply(_ views: BoardViews, previous: BoardViews) {
        for (id, fields) in views.spaces where previous.spaces[id] != fields {
            #if MOBILE
            let key = "board." + id
            var saved = defaults.dictionary(forKey: key) ?? [:]
            saved["sort"] = fields["sort"]?.first ?? "manual"
            saved["view"] = fields["list"]?.first ?? "board"
            #else
            let key = SettingKey.boardFilters(forProject: id)
            var saved: [String: Any] = [:]
            defaults.set(fields["sort"]?.first ?? "manual", forKey: SettingKey.boardSort(forProject: id))
            defaults.set(fields["list"]?.first ?? "kanban", forKey: "boardLayout." + id)
            #endif
            for name in ["modules", "types", "labels", "priorities"] {
                let ids = fields[name] ?? []
                if (saved[name] as? [String])?.sorted() != ids { saved[name] = ids }
            }
            saved["due"] = fields["due"]?.first ?? "any"
            saved["hideDone"] = fields["hideDone"]?.first ?? "false"
            defaults.set(saved, forKey: key)
        }
    }
}

@MainActor
final class SyncStatus: ObservableObject {
    static let shared = SyncStatus()
    @Published var text = "Connecting"
    @Published var last: Date?
    @Published var backups: [URL] = []
    @Published var conflict: BoardSync.Conflict?
    @Published var running = false
    @Published var paused = false
    @Published var upload = 0
    @Published var usage: BoardSync.Usage?
    @Published var cleanupPending = false
    @Published var warning: String?
    private var engine: BoardSync?
    private var preferences: ViewPreferences?
    private var reload: () -> Void = {}
    private var ready: () -> Bool = { false }

    func attach(_ profile: SyncProfile, path: String, publisher: Bool,
                defaults: UserDefaults, spaces: @escaping () -> [String],
                ready: @escaping () -> Bool, received: @escaping () -> Void) async {
        preferences = ViewPreferences(defaults: defaults, spaces: spaces)
        self.ready = ready
        reload = received
        if engine == nil {
            do {
                engine = try BoardSync(profile: profile, path: path, publisher: publisher)
                backups = try await engine?.backups() ?? []
            } catch {
                text = "Cannot open sync state"
                warning = "Your edits are local. Check your pairing before continuing."
                return
            }
        }
        while !Task.isCancelled {
            if !paused && conflict == nil {
                if ready() { await sync() }
                else { text = "Waiting for edit" }
            }
            try? await Task.sleep(for: .seconds(warning == nil ? 3 : 15))
        }
    }

    private func exchange(_ engine: BoardSync, choice: Bool? = nil) async throws -> BoardSync.Outcome {
        guard let preferences else { return .retry }
        let base = await engine.views
        var outgoing: BoardViews? = (base ?? BoardViews()).merging(preferences.read(), since: base)
        #if !MOBILE
        // Wait for the upgraded iPhone before publishing the first view revision.
        if base == nil { outgoing = nil }
        #endif
        let result = try await engine.step(preferLocal: choice, preferences: outgoing)
        if result == .received, let incoming = await engine.views, incoming != base {
            let current = preferences.read()
            preferences.apply(incoming.merging(current, since: base), previous: current)
        }
        return result
    }

    func sync(preferLocal: Bool? = nil) async {
        guard let engine, !running, !paused, ready() else { return }
        running = true
        defer { running = false }
        do {
            var outcome = try await exchange(engine, choice: preferLocal)
            if outcome == .received {
                reload()
                // A merge may have kept local edits that still need publishing.
                outcome = try await exchange(engine)
                if outcome == .received { reload() }
            }
            conflict = await engine.conflict
            let measured = await engine.usage
            if measured != usage { usage = measured }
            cleanupPending = await engine.cleanupPending
            let bytes = await engine.lastUpload
            if outcome != .current || last == nil || upload != bytes {
                backups = try await engine.backups()
                upload = await engine.lastUpload
            }
            warning = nil
            switch outcome {
            case .conflict: text = "Resolve in Settings"
            case .retry, .received: text = "Syncing…"
            case .sent, .current:
                last = Date()
                text = SyncProfile.paired ? "Synced" : "Synced · pairing temporary"
            }
        } catch {
            if Task.isCancelled { return }
            if let urlError = error as? URLError, urlError.code == .dataLengthExceedsMaximum {
                text = "Update too large"
                warning = "This change exceeds the sync upload limit. Reduce the attachment size."
            } else if let urlError = error as? URLError, [.notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost].contains(urlError.code) {
                text = "Offline · retrying"
                warning = "Changes stay on this device until it reconnects."
            } else {
                text = "Sync failed · retrying"
                warning = "Saved locally. Check the connection and pairing before trying again."
            }
        }
    }

    func restore(_ file: URL) async {
        guard !running, ready(), let engine else { return }
        running = true
        do {
            try await engine.restore(file)
            reload()
            backups = try await engine.backups()
            warning = nil
            text = "Restored · pending sync"
        } catch {
            warning = "Could not restore this backup. The workspace may have changed."
        }
        running = false
    }
}

struct SyncBadge: View {
    @ObservedObject private var status = SyncStatus.shared
    let profile: SyncProfile
    let path: String
    let publisher: Bool
    let defaults: UserDefaults
    let spaces: () -> [String]
    var active = true
    var ready: () -> Bool = { true }
    var received: () -> Void = {}

    var body: some View {
        let visible = SyncProfile.dedicated || status.paused || status.warning != nil || status.conflict != nil
        Label((SyncProfile.dedicated ? "Preview · " : "Sync · ") + (status.paused ? "Paused" : status.text),
              systemImage: status.conflict != nil || status.warning != nil ? "exclamationmark.icloud" : "arrow.triangle.2.circlepath.icloud")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .frame(height: visible ? nil : 0)
            .clipped()
            .accessibilityHidden(!visible)
            .task(id: active) {
                if active { await status.attach(profile, path: path, publisher: publisher, defaults: defaults, spaces: spaces, ready: ready, received: received) }
            }
    }
}

struct SyncSettings: View {
    @ObservedObject private var status = SyncStatus.shared
    @ViewState private var selected: URL?
    @ViewState private var resolving = false

    private func timestamp(_ url: URL) -> String {
        let stamp = Double(url.lastPathComponent.prefix(13)) ?? 0
        return Date(timeIntervalSince1970: stamp / 1000).formatted(date: .abbreviated, time: .standard)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(status.paused ? "Paused" : status.text, systemImage: "lock.icloud")
                    .font(.headline)
                Spacer()
                if status.running { ProgressView().controlSize(.small) }
            }
            Group {
                Text(SyncProfile.paired ? "Paired in Keychain · End-to-end encrypted" : "Temporary session · Keychain unavailable")
                if let last = status.last { Text("Last checked \(last.formatted(date: .omitted, time: .standard))") }
                if status.upload > 0 { Text("Last upload \(ByteCountFormatter.string(fromByteCount: Int64(status.upload), countStyle: .file))") }
            }.font(.caption).foregroundStyle(.secondary)
            if let usage = status.usage {
                let fraction = Double(usage.bytes) / Double(BoardSync.Usage.capacity)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Cloud storage").foregroundStyle(.primary)
                        Text(fraction, format: .percent.precision(.fractionLength(1))).monospacedDigit()
                    }.font(.subheadline.weight(.medium))
                    ProgressView(value: min(1, fraction))
                        .progressViewStyle(.linear)
                        .tint(fraction >= 0.8 ? Color.orange : Color.accentColor)
                        .accessibilityLabel("Cloud storage used")
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(usage.bytes), countStyle: .decimal)) of 1 GB · Free plan")
                    if status.cleanupPending {
                        Text("History cleanup paused. OpenBoard will retry automatically.")
                    } else if fraction >= 0.8 {
                        Text("Storage is nearly full. Large attachments may stop syncing.")
                    } else {
                        Text("Older sync changes are combined automatically. Task history is kept.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .font(.caption).foregroundStyle(.secondary)
            }
            #if !MOBILE
            if !SyncProfile.dedicated, let profile = SyncProfile.preview {
                PairPhone(profile: profile)
            }
            #endif
            if let warning = status.warning { Text(warning).font(.callout) }
            if let conflict = status.conflict {
                Text(conflict.independentFields ? "Both devices edited the same data. Choose which conflicting fields to keep." :
                        "The changes can’t be combined. Choose one entire board version. Both copies are backed up here.")
                    .font(.callout)
                Button("Resolve conflict") { resolving = true }
                    .disabled(status.running || status.paused)
                    .confirmationDialog("Which version should win?", isPresented: $resolving, titleVisibility: .visible) {
                        Button("This device") { Task { await status.sync(preferLocal: true) } }
                        Button("Cloud copy") { Task { await status.sync(preferLocal: false) } }
                        Button("Cancel", role: .cancel) {}
                    }
            }
            HStack {
                Button(status.paused ? "Resume" : "Pause") {
                    status.paused.toggle()
                    if !status.paused && status.conflict == nil { Task { await status.sync() } }
                }
                if status.conflict == nil {
                    Button("Sync now") { Task { await status.sync() } }.disabled(status.paused)
                }
            }.disabled(status.running)
            Divider()
            Menu {
                ForEach(status.backups, id: \.self) { url in
                    Button(timestamp(url)) { selected = url }
                }
            } label: { Label("Restore backup", systemImage: "clock.arrow.circlepath") }
            .disabled(status.backups.isEmpty || status.conflict != nil || status.running)
            .confirmationDialog("Restore all synced boards from this backup?", isPresented: Binding(
                get: { selected != nil }, set: { if !$0 { selected = nil } }), titleVisibility: .visible, presenting: selected) { file in
                Button("Restore boards", role: .destructive) { Task { await status.restore(file) } }
                Button("Cancel", role: .cancel) {}
            } message: { file in
                Text("Restore all boards from \(timestamp(file)). The current version will be backed up first. The restored data will sync to paired devices.")
            }
            Text("Up to 10 encrypted backups on this device. Restoring affects all paired devices.")
                .font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
        #if MOBILE
        .buttonStyle(.bordered)
        #else
        .glassButton()
        #endif
    }
}
#endif
