import Foundation

/// Reads/writes the shared snapshot in the App Group container.
///
/// Free sideloading tools (AltStore / SideStore) may rewrite the App Group ID
/// when they re-sign the app, and record what they actually granted in the
/// `ALTAppGroups` Info.plist key. To survive that, we try every candidate
/// group: the granted ones first, then the configured one. Writes go to all
/// accessible candidates; reads take the newest snapshot found.
///
/// 0.2.6 diagnostic: the CarPlay widget stayed on its placeholder while the
/// phone app synced normally, which means either the app could not write
/// the shared snapshot, or the widget extension could not read the same
/// container (the sideload re-sign can grant different groups to the app
/// and to the extension). `diagnosticLines()` reports, per candidate and
/// without printing any group ID, whether the container is reachable and
/// whether a decodable snapshot is present, so a screenshot from the app
/// settings and one from the widget can be compared directly.
enum SharedStore {
    private static let fileName = "lyric-snapshot.json"
    private static let defaultsKey = "lyricSnapshotData"
    private static let lastSaveKey = "sharedStoreLastSaveDiagnostic"

    static var configuredGroupID: String {
        Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String
            ?? "group.com.yuyuan.lyricstranslator.x7k2p9.shared"
    }

    /// Groups the sideloading tool says it granted, if it recorded any.
    static var grantedGroupIDs: [String] {
        Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
    }

    static var candidateGroupIDs: [String] {
        var ids: [String] = []
        ids.append(contentsOf: grantedGroupIDs)
        if !ids.contains(configuredGroupID) {
            ids.append(configuredGroupID)
        }
        return ids
    }

    static func save(_ snapshot: LyricSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else {
            recordLastSave("encode failed")
            return
        }
        var containerWrites = 0
        var defaultsWrites = 0
        for groupID in candidateGroupIDs {
            if let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                do {
                    try data.write(to: container.appendingPathComponent(fileName),
                                   options: .atomic)
                    containerWrites += 1
                } catch {
                    // Counted below via the summary; keep trying others.
                }
            }
            if let defaults = UserDefaults(suiteName: groupID) {
                defaults.set(data, forKey: defaultsKey)
                // Read back: a suite we are not entitled to may accept the
                // set call and still never share it with the extension.
                if defaults.data(forKey: defaultsKey) == data {
                    defaultsWrites += 1
                }
            }
        }
        recordLastSave(
            "candidates=\(candidateGroupIDs.count) "
                + "containerWrites=\(containerWrites) "
                + "defaultsWrites=\(defaultsWrites) "
                + "lines=\(snapshot.lines.count) playing=\(snapshot.isPlaying ? 1 : 0)"
        )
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

    // MARK: - Diagnostics (0.2.6)

    private static func recordLastSave(_ summary: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        UserDefaults.standard.set("\(stamp) \(summary)", forKey: lastSaveKey)
    }

    static var lastSaveDiagnostic: String {
        UserDefaults.standard.string(forKey: lastSaveKey) ?? "no save recorded yet"
    }

    /// One line per candidate group plus a snapshot summary. Contains no
    /// group IDs, account data or song titles — only reachability flags
    /// and counts, safe to screenshot and share.
    static func diagnosticLines() -> [String] {
        var lines: [String] = []
        lines.append(
            "ALTAppGroups=\(grantedGroupIDs.count) candidates=\(candidateGroupIDs.count)"
        )
        for (index, groupID) in candidateGroupIDs.enumerated() {
            let kind = grantedGroupIDs.contains(groupID) ? "granted" : "configured"
            let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID)
            var fileState = "no-container"
            if let container {
                let url = container.appendingPathComponent(fileName)
                if let data = try? Data(contentsOf: url) {
                    fileState = (try? JSONDecoder().decode(LyricSnapshot.self, from: data)) != nil
                        ? "file-ok" : "file-undecodable"
                } else {
                    fileState = "file-missing"
                }
            }
            var defaultsState = "no-suite"
            if let defaults = UserDefaults(suiteName: groupID) {
                if let data = defaults.data(forKey: defaultsKey) {
                    defaultsState = (try? JSONDecoder().decode(LyricSnapshot.self, from: data)) != nil
                        ? "defaults-ok" : "defaults-undecodable"
                } else {
                    defaultsState = "defaults-empty"
                }
            }
            lines.append(
                "#\(index) \(kind) container=\(container != nil ? 1 : 0) "
                    + "\(fileState) \(defaultsState)"
            )
        }
        if let snapshot = load() {
            let age = Int(Date().timeIntervalSince(snapshot.updatedAt))
            lines.append(
                "snapshot=found track=\(snapshot.track != nil ? 1 : 0) "
                    + "lines=\(snapshot.lines.count) "
                    + "playing=\(snapshot.isPlaying ? 1 : 0) ageSec=\(age)"
            )
        } else {
            lines.append("snapshot=none")
        }
        return lines
    }

    /// Compact one-line version for the widget's empty state, where space
    /// is tiny: candidates / reachable containers / decodable snapshots.
    static var compactDiagnostic: String {
        var containers = 0
        var decodable = 0
        for groupID in candidateGroupIDs {
            if let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                containers += 1
                if let data = try? Data(
                    contentsOf: container.appendingPathComponent(fileName)),
                   (try? JSONDecoder().decode(LyricSnapshot.self, from: data)) != nil {
                    decodable += 1
                }
            }
            if let data = UserDefaults(suiteName: groupID)?.data(forKey: defaultsKey),
               (try? JSONDecoder().decode(LyricSnapshot.self, from: data)) != nil {
                decodable += 1
            }
        }
        return "診斷 W026 候選\(candidateGroupIDs.count) "
            + "容器\(containers) 可讀\(decodable) "
            + "快照\(load() != nil ? 1 : 0)"
    }
}
