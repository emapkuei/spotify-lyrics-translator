import Foundation

/// Clock for manual sync mode (the default, no Spotify Premium / no
/// Developer App needed). The user starts this clock when the song starts
/// playing in Spotify; the app then advances lyrics locally.
///
/// `baseProgress` is the raw song position (seconds) at `anchorDate`,
/// excluding `offset`. The displayed lyric position is raw + offset, so
/// adjusting the offset nudges lyrics earlier/later without losing the
/// underlying song position.
struct ManualSyncClock: Equatable {
    private(set) var baseProgress: TimeInterval = 0
    private(set) var anchorDate: Date = Date()
    private(set) var isPlaying: Bool = false
    /// Lyric shift in seconds. Positive advances the displayed position,
    /// so lyrics appear earlier (use when lyrics lag behind the singing);
    /// negative delays them (use when lyrics run ahead).
    private(set) var offset: TimeInterval = 0

    init() {}

    func rawProgress(at date: Date) -> TimeInterval {
        guard isPlaying else { return baseProgress }
        return baseProgress + max(0, date.timeIntervalSince(anchorDate))
    }

    /// Position used to pick the current lyric line, clamped to the track.
    func effectiveProgress(at date: Date, duration: TimeInterval = 0) -> TimeInterval {
        var value = rawProgress(at: date) + offset
        value = max(0, value)
        if duration > 0 { value = min(value, duration) }
        return value
    }

    mutating func start(at date: Date) {
        anchorDate = date
        isPlaying = true
    }

    mutating func pause(at date: Date) {
        baseProgress = rawProgress(at: date)
        anchorDate = date
        isPlaying = false
    }

    /// Jump the song position by `delta` seconds (e.g. -5 / +5).
    mutating func seek(by delta: TimeInterval, at date: Date, duration: TimeInterval = 0) {
        baseProgress = clamp(rawProgress(at: date) + delta, duration: duration)
        anchorDate = date
    }

    /// Jump so the displayed lyric position becomes `target` seconds
    /// (used when the user taps a lyric line).
    mutating func seek(toLyricTime target: TimeInterval, at date: Date, duration: TimeInterval = 0) {
        baseProgress = clamp(target - offset, duration: duration)
        anchorDate = date
    }

    mutating func adjustOffset(by delta: TimeInterval) {
        offset += delta
    }

    mutating func reset(at date: Date) {
        baseProgress = 0
        anchorDate = date
        isPlaying = false
        offset = 0
    }

    private func clamp(_ value: TimeInterval, duration: TimeInterval) -> TimeInterval {
        var result = max(0, value)
        if duration > 0 { result = min(result, duration) }
        return result
    }
}
