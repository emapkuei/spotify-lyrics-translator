import ActivityKit
import Foundation

/// Starts / updates / ends the lyrics Live Activity. On iOS 26+ the same
/// activity also appears on the CarPlay Dashboard (small family).
///
/// 0.2.6 changes, after CarPlay kept showing the system "enable Live
/// Activities" placeholder while every toggle was on:
/// - `Activity.request` errors are recorded instead of swallowed by `try?`,
///   and the last event is readable from Settings diagnostics.
/// - An already-running activity (e.g. after an app relaunch) is adopted
///   instead of requesting a duplicate; extra duplicates are ended.
/// - A transient snapshot with no track no longer ends the activity; only
///   an explicit `end()` (toggle off / sign out) or a track change does.
/// - `staleDate` is the end of the track, not the next lyric line. The old
///   value went stale seconds after the app was suspended (background
///   keep-alive off), which can make CarPlay drop the card entirely.
@MainActor
final class LiveActivityManager {
    private var activity: Activity<LyricsActivityAttributes>?
    private var activityTrackID: String?
    private var lastState: LyricsActivityAttributes.ContentState?

    private static let lastEventKey = "liveActivityLastEventDiagnostic"

    var isSupported: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    // MARK: - Diagnostics (0.2.6)

    static func record(_ event: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        UserDefaults.standard.set("\(stamp) \(event)", forKey: lastEventKey)
    }

    static var lastEventDiagnostic: String {
        UserDefaults.standard.string(forKey: lastEventKey) ?? "no live activity event yet"
    }

    /// Authorization + existing-activity summary for Settings. No song
    /// titles or personal data, only flags, counts and states.
    static func diagnosticLines() -> [String] {
        let auth = ActivityAuthorizationInfo()
        let existing = Activity<LyricsActivityAttributes>.activities
        let states = existing.map { "\($0.activityState)" }.joined(separator: ",")
        return [
            "areActivitiesEnabled=\(auth.areActivitiesEnabled ? 1 : 0) "
                + "frequentPushesEnabled=\(auth.frequentPushesEnabled ? 1 : 0)",
            "existingActivities=\(existing.count)"
                + (states.isEmpty ? "" : " states=\(states)"),
            "lastEvent: \(lastEventDiagnostic)",
        ]
    }

    func update(snapshot: LyricSnapshot, enabled: Bool) {
        guard enabled else {
            Self.record("update skipped: in-app toggle off")
            end()
            return
        }
        guard isSupported else {
            Self.record("update skipped: areActivitiesEnabled=0")
            return
        }
        guard let track = snapshot.track else {
            // Transient empty snapshot (searching / mode switch). Ending
            // here killed a healthy activity; keep it until a real track
            // replaces it or end() is called explicitly.
            Self.record("update skipped: no track (kept existing activity)")
            return
        }
        let index = snapshot.currentLineIndex(at: Date())
        let current = index.flatMap { snapshot.lines.indices.contains($0) ? snapshot.lines[$0] : nil }
        let next = index.flatMap { snapshot.lines.indices.contains($0 + 1) ? snapshot.lines[$0 + 1] : nil }
        let state = LyricsActivityAttributes.ContentState(
            original: current?.original.isEmpty == false ? current!.original : "♪",
            translation: current?.translation,
            nextOriginal: next?.original,
            isPlaying: snapshot.isPlaying
        )

        adoptExistingActivityIfNeeded(for: track)

        if activity == nil || activityTrackID != track.id {
            end()
            let attributes = LyricsActivityAttributes(trackTitle: track.title,
                                                      artist: track.artist)
            let content = ActivityContent(state: state, staleDate: staleDate(for: snapshot))
            do {
                activity = try Activity.request(attributes: attributes, content: content)
                activityTrackID = track.id
                lastState = state
                Self.record("request ok lines=\(snapshot.lines.count) "
                                + "playing=\(snapshot.isPlaying ? 1 : 0)")
            } catch {
                activity = nil
                activityTrackID = nil
                lastState = nil
                let nsError = error as NSError
                Self.record("request FAILED \(nsError.domain) code=\(nsError.code) "
                                + "\(error.localizedDescription)")
            }
            return
        }

        guard state != lastState else { return }
        lastState = state
        let content = ActivityContent(state: state, staleDate: staleDate(for: snapshot))
        let currentActivity = activity
        Task {
            await currentActivity?.update(content)
            Self.record("update ok")
        }
    }

    /// After an app relaunch `activity` is nil but the system may still
    /// hold our previous activity. Adopt it when it is for the same track
    /// (attributes are immutable, so title+artist is the match we have);
    /// end duplicates so CarPlay never has to choose between stale cards.
    private func adoptExistingActivityIfNeeded(for track: TrackInfo) {
        if let activity,
           activity.activityState == .ended || activity.activityState == .dismissed {
            self.activity = nil
            activityTrackID = nil
            lastState = nil
        }
        guard activity == nil else { return }
        let existing = Activity<LyricsActivityAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
        guard !existing.isEmpty else { return }
        if let match = existing.first(where: {
            $0.attributes.trackTitle == track.title
                && $0.attributes.artist == track.artist
        }) {
            activity = match
            activityTrackID = track.id
            lastState = nil // force the next update through
            Self.record("adopted existing activity (total=\(existing.count))")
            for extra in existing where extra.id != match.id {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
        } else {
            Self.record("existing activity for other track (total=\(existing.count)); "
                            + "will replace")
            for extra in existing {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        activityTrackID = nil
        lastState = nil
        Self.record("end requested")
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// When the card may be considered stale. Previously this was the next
    /// lyric line, so a suspended app left a stale card within seconds.
    /// Use the end of the track (plus a grace minute); paused or unknown
    /// duration gets no stale date.
    private func staleDate(for snapshot: LyricSnapshot) -> Date? {
        guard snapshot.isPlaying else { return nil }
        if let duration = snapshot.track?.duration, duration > 0 {
            let remaining = max(0, duration - snapshot.anchorProgress)
            return snapshot.anchorDate.addingTimeInterval(remaining + 60)
        }
        return Date().addingTimeInterval(30 * 60)
    }
}
