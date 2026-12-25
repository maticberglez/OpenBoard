import Foundation
import CryptoKit
#if !MOBILE && !SYNC_TEST
import OpenBoardCore
#endif

// The preview is deliberately isolated from both devices' main stores.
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

actor BoardSync {
    private struct Checkpoint: Codable {
        let tag: String
        let digest: Data
    }

    private let profile: SyncProfile
    private let db: ProjectStore
    private let stateFile: URL
    private let publisher: Bool
    private let session: URLSession
    private var checkpoint: Checkpoint?
    private var version: Int64?
    private var local: String?
    private var digest: Data?
    private var busy = false

    enum Outcome: Equatable { case current, received, sent, conflict }

    init(profile: SyncProfile, path: String, publisher: Bool) throws {
        self.profile = profile
        self.publisher = publisher
        db = try ProjectStore.open(path: path)
        stateFile = URL(fileURLWithPath: path + ".checkpoint")
        if FileManager.default.fileExists(atPath: stateFile.path) {
            checkpoint = try JSONDecoder().decode(Checkpoint.self, from: Data(contentsOf: stateFile))
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config, delegate: NoSyncRedirects(), delegateQueue: nil)
    }

    private func remember(_ tag: String, _ hash: Data) throws {
        let next = Checkpoint(tag: tag, digest: hash)
        try JSONEncoder().encode(next).write(to: stateFile, options: .atomic)
        checkpoint = next
    }

    private func request(_ method: String) -> URLRequest {
        var request = URLRequest(url: profile.endpoint)
        request.httpMethod = method
        request.setValue("Bearer " + profile.token, forHTTPHeaderField: "Authorization")
        return request
    }

    private func exchange(_ request: URLRequest) async throws -> (Data, Int, String?) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response.statusCode, response.value(forHTTPHeaderField: "ETag"))
    }

    func step() async throws -> Outcome {
        guard !busy else { return .current }
        busy = true
        defer { busy = false }
        let current = try db.dataVersion()
        if version != current {
            local = try db.syncSnapshot()
            digest = Data(SHA256.hash(data: Data(local!.utf8)))
            version = current
        }
        guard let local, let digest else { throw URLError(.cannotDecodeContentData) }
        var poll = request("GET")
        poll.setValue(checkpoint?.tag, forHTTPHeaderField: "If-None-Match")
        let (body, status, tag) = try await exchange(poll)
        let key = SymmetricKey(data: profile.key)
        let context = Data(profile.workspace.uuidString.utf8)
        switch status {
        case 200:
            guard let tag else { throw URLError(.badServerResponse) }
            let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: body), using: key, authenticating: context)
            let raw = try (bytes as NSData).decompressed(using: .lzfse) as Data
            let remoteHash = Data(SHA256.hash(data: raw))
            if digest == remoteHash {
                try remember(tag, digest)
                return .current
            }
            // Only a new, empty receiving store may bootstrap without a common base.
            let initial = try checkpoint == nil && !publisher && db.projects(includeArchived: true).isEmpty
            guard initial || checkpoint?.digest == digest,
                  let incoming = String(data: raw, encoding: .utf8),
                  try db.syncApply(expected: local, incoming: incoming) else { return .conflict }
            version = nil
            try remember(tag, remoteHash)
            return .received
        case 204:
            guard publisher && checkpoint == nil else { throw URLError(.resourceUnavailable) }
        case 304:
            guard let checkpoint, tag == checkpoint.tag else { throw URLError(.badServerResponse) }
            if digest == checkpoint.digest { return .current }
        default:
            throw URLError(.badServerResponse)
        }
        var put = request("PUT")
        if let checkpoint { put.setValue(checkpoint.tag, forHTTPHeaderField: "If-Match") }
        else { put.setValue("*", forHTTPHeaderField: "If-None-Match") }
        let compressed = try (Data(local.utf8) as NSData).compressed(using: .lzfse) as Data
        put.httpBody = try AES.GCM.seal(compressed, using: key, authenticating: context).combined
        put.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, code, updated) = try await exchange(put)
        if code == 412 { return .conflict }
        guard code == 200, let updated else { throw URLError(.badServerResponse) }
        try remember(updated, digest)
        return .sent
    }
}

#if !SYNC_TEST
import SwiftUI

extension SyncProfile {
    static let preview: SyncProfile? = {
        guard let encoded = ProcessInfo.processInfo.environment["OPENBOARD_PREVIEW"] else { return nil }
        return try? decode(encoded)
    }()
}

struct SyncBadge: View {
    let profile: SyncProfile
    let path: String
    let publisher: Bool
    var active = true
    var ready: () -> Bool = { true }
    var received: () -> Void = {}
    @ViewState private var status = "Connecting"

    var body: some View {
        Text("Preview copy · " + status)
            .font(.caption.weight(.medium))
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .task(id: active) {
                guard active else { return }
                guard let sync = try? BoardSync(profile: profile, path: path, publisher: publisher) else {
                    status = "Cannot open preview"
                    return
                }
                while !Task.isCancelled {
                    var delay = 3
                    if ready() {
                        do {
                            let outcome = try await sync.step()
                            if outcome == .received { received() }
                            if outcome == .conflict {
                                status = "Conflict · sync paused"
                                return
                            }
                            status = "Synced"
                        } catch {
                            status = "Offline · retrying"
                            delay = 15
                        }
                    } else { status = "Waiting for edit" }
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
    }
}
#endif
