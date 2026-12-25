import Foundation

// Seed from a disposable copy and verify it through a fresh receiving store.
@main
struct Verify {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        guard root.deletingLastPathComponent().path == URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath().path, root.lastPathComponent.hasPrefix("OpenBoard-Live-"),
              let encoded = ProcessInfo.processInfo.environment["OPENBOARD_PREVIEW"] else {
            throw URLError(.badURL)
        }
        let profile = try SyncProfile.decode(encoded)
        let path = root.appendingPathComponent("mac.sqlite").path
        guard FileManager.default.fileExists(atPath: path) else { throw URLError(.fileDoesNotExist) }
        let source = try ProjectStore.open(path: path)
        let before = try source.syncSnapshot()
        let sender = try BoardSync(profile: profile, path: path, publisher: true)
        let result = try await sender.step()
        guard result == .sent || result == .current else { throw URLError(.cannotWriteToFile) }
        let pathB = root.appendingPathComponent(UUID().uuidString + ".sqlite").path
        let receiver = try BoardSync(profile: profile, path: pathB, publisher: false)
        guard try await receiver.step() == .received,
              try ProjectStore.open(path: pathB).syncSnapshot() == before,
              try await receiver.step() == .current else { throw URLError(.cannotDecodeContentData) }
        print("Verified encrypted round trip and conditional GET", before.utf8.count, "bytes")
    }
}
