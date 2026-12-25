import Foundation

@main
struct Check {
    static func main() async throws {
        let profile = try SyncProfile.decode(ProcessInfo.processInfo.environment["OPENBOARD_PREVIEW"]!)
        let root = CommandLine.arguments[1]
        let store = try ProjectStore.open(path: root + "/a.sqlite")
        let peer = try ProjectStore.open(path: root + "/b.sqlite")
        let a = try BoardSync(profile: profile, path: root + "/a.sqlite", publisher: true)
        let b = try BoardSync(profile: profile, path: root + "/b.sqlite", publisher: false)
        func expect(_ result: BoardSync.Outcome, _ expected: BoardSync.Outcome) {
            precondition(result == expected)
            print(result)
        }
        try await expect(a.step(), .sent)
        try await expect(b.step(), .received)
        let before = try store.syncSnapshot()
        let copy = try peer.syncSnapshot()
        precondition(before == copy)
        print("Initial round trip", copy.utf8.count, "bytes")
        _ = try peer.createProject(name: "Peer test " + UUID().uuidString)
        try await expect(b.step(), .sent)
        try await expect(a.step(), .received)
        try await expect(a.step(), .current)
        _ = try store.createProject(name: "Mac test " + UUID().uuidString)
        _ = try peer.createProject(name: "Phone test " + UUID().uuidString)
        try await expect(a.step(), .sent)
        try await expect(b.step(), .conflict)
        print("Both directions and conflict protection passed")
    }
}
