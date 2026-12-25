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
            fflush(stdout)
        }
        if try store.projects(includeArchived: true).isEmpty {
            _ = try store.createProject(name: "Sync check")
        }
        try await expect(a.step(), .sent)
        try await expect(b.step(downloadOnly: true), .received)
        let before = try store.syncSnapshot()
        let copy = try peer.syncSnapshot()
        precondition(before == copy)
        print("Initial round trip", copy.utf8.count, "bytes")
        _ = try peer.createProject(name: "Peer test " + UUID().uuidString)
        do {
            _ = try await b.step(downloadOnly: true)
            preconditionFailure("Pairing must not publish local edits")
        } catch let error as URLError {
            precondition(error.code == .cannotWriteToFile)
        }
        try await expect(a.step(), .current)
        try await expect(b.step(), .sent)
        try await expect(a.step(), .received)
        try await expect(a.step(), .current)
        _ = try store.createProject(name: "Mac test " + UUID().uuidString)
        _ = try peer.createProject(name: "Phone test " + UUID().uuidString)
        try await expect(a.step(), .sent)
        try await expect(b.step(), .received)
        try await expect(b.step(), .sent)
        try await expect(a.step(), .received)
        let project = try store.projects(includeArchived: false)[0]
        let lane = try store.lanes(projectId: project.id)[0]
        var item = try store.createTask(laneId: lane.id, title: UUID().uuidString, atTop: false)
        try await expect(a.step(), .sent)
        try await expect(b.step(), .received)
        item.title = UUID().uuidString
        _ = try store.updateTask(task: item)
        item.title = UUID().uuidString
        _ = try peer.updateTask(task: item)
        try await expect(a.step(), .sent)
        try await expect(b.step(), .conflict)
        try await expect(b.step(preferLocal: true), .received)
        try await expect(b.step(), .sent)
        try await expect(a.step(), .received)
        let restored = try BoardSync(profile: profile, path: root + "/b.sqlite", publisher: false)
        try await expect(restored.step(), .current)
        let current = try peer.syncSnapshot()
        let backups = try await restored.backups()
        try await restored.restore(backups.last!)
        let prior = try peer.syncSnapshot()
        precondition(prior != current)
        try await restored.restore(restored.backups()[0])
        let recovered = try peer.syncSnapshot()
        precondition(recovered == current)
        let fresh = try BoardSync(profile: profile, path: root + "/fresh.sqlite", publisher: false)
        try await expect(fresh.step(downloadOnly: true), .received)
        let replay = try ProjectStore.open(path: root + "/fresh.sqlite").syncSnapshot()
        precondition(replay == current)
        let original = BoardViews(spaces: [project.id: ["sort": ["priority"], "labels": ["a", "b"], "modules": ["m", "n"]]])
        try await expect(restored.step(preferences: original), .sent)
        try await expect(a.step(), .received)
        let received = await a.views
        precondition(received == original)
        var desktop = original
        desktop.spaces[project.id]?["sort"] = ["title"]
        var phone = original
        phone.spaces[project.id]?["labels"] = []
        try await expect(a.step(preferences: desktop), .sent)
        try await expect(restored.step(preferences: phone), .received)
        let combined = desktop.merging(phone, since: original)
        precondition(combined.spaces[project.id]?["labels"] == [] && combined.spaces[project.id]?["sort"] == ["title"])
        try await expect(restored.step(preferences: combined), .sent)
        try await expect(a.step(), .received)
        try await expect(a.step(preferences: combined), .current)
        let unchanged = try store.syncSnapshot()
        precondition(unchanged == current)
        _ = try store.createProject(name: UUID().uuidString)
        try await expect(a.step(), .sent)
        let clean = try BoardSync(profile: profile, path: root + "/clean.sqlite", publisher: false)
        try await expect(clean.step(downloadOnly: true), .received)
        let replayed = await clean.views
        precondition(replayed == combined)
        let cleanSnapshot = try ProjectStore.open(path: root + "/clean.sqlite").syncSnapshot()
        let latest = try store.syncSnapshot()
        precondition(cleanSnapshot == latest)
        print("View-only sync, clearing, concurrent choices and mixed revision replay passed")
        print("Delta replay, offline merge, explicit conflict choice, restart and backup recovery passed")
    }
}
