import ActivityKit
import Foundation

/// Starts / updates / ends the lyrics Live Activity. On iOS 26+ the same
/// activity also appears on the CarPlay Dashboard (small family).
@MainActor
final class LiveActivityManager {
    private var activity: Activity<LyricsActivityAttributes>?
    private var activityTrackID: String?
    private var lastState: LyricsActivityAttributes.ContentState?

    var isSupported: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func update(snapshot: LyricSnapshot, enabled: Bool) {
        guard enabled, isSupported, let track = snapshot.track else {
            end()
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

        if activity == nil || activityTrackID != track.id {
            end()
            let attributes = LyricsActivityAttributes(trackTitle: track.title,
                                                      artist: track.artist)
            let content = ActivityContent(state: state, staleDate: staleDate(for: snapshot))
            activity = try? Activity.request(attributes: attributes, content: content)
            activityTrackID = track.id
            lastState = state
            return
        }

        guard state != lastState else { return }
        lastState = state
        let content = ActivityContent(state: state, staleDate: staleDate(for: snapshot))
        Task { await activity?.update(content) }
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        activityTrackID = nil
        lastState = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private func staleDate(for snapshot: LyricSnapshot) -> Date? {
        guard snapshot.isPlaying,
              let index = snapshot.currentLineIndex(at: Date()),
              snapshot.lines.indices.contains(index + 1) else { return nil }
        return snapshot.date(forLineAt: index + 1)
    }
}
