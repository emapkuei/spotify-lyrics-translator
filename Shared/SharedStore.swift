import Foundation

/// Reads/writes the shared snapshot in the App Group container.
///
/// Free sideloading tools (AltStore / SideStore) may rewrite the App Group ID
/// when they re-sign the app, and record what they actually granted in the
/// `ALTAppGroups` Info.plist key. To survive that, we try every candidate
/// group: the granted ones first, then the configured one. Writes go to all
/// accessible candidates; reads take the newest snapshot found.
enum SharedStore {
    private static let fileName = "lyric-snapshot.json"
    private static let defaultsKey = "lyricSnapshotData"

    static var configuredGroupID: String {
        Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String
            ?? "group.com.yuyuan.lyricstranslator.x7k2p9.shared"
    }

    static var candidateGroupIDs: [String] {
        var ids: [String] = []
        if let granted = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            ids.append(contentsOf: granted)
        }
        if !ids.contains(configuredGroupID) {
            ids.append(configuredGroupID)
        }
        return ids
    }

    static func save(_ snapshot: LyricSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        for groupID in candidateGroupIDs {
            if let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                try? data.write(to: container.appendingPathComponent(fileName),
                                options: .atomic)
            }
            UserDefaults(suiteName: groupID)?.set(data, forKey: defaultsKey)
        }
    }

    static func load() -> LyricSnapshot? {
        var best: LyricSnapshot?
        for groupID in candidateGroupIDs {
            var candidates: [Data] = []
            if let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID),
               let data = try? Data(contentsOf: container.appendingPathComponent(fileName)) {
                candidates.append(data)
            }
            if let data = UserDefaults(suiteName: groupID)?.data(forKey: defaultsKey) {
                candidates.append(data)
            }
            for data in candidates {
                if let snapshot = try? JSONDecoder().decode(LyricSnapshot.self, from: data),
                   best == nil || snapshot.updatedAt > best!.updatedAt {
                    best = snapshot
                }
            }
        }
        return best
    }
}
