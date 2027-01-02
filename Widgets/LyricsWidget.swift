import SwiftUI
import WidgetKit

struct LyricsEntry: TimelineEntry {
    var date: Date
    var snapshot: LyricSnapshot
}

struct LyricsTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> LyricsEntry {
        LyricsEntry(date: Date(), snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (LyricsEntry) -> Void) {
        completion(LyricsEntry(date: Date(), snapshot: SharedStore.load() ?? .empty))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LyricsEntry>) -> Void) {
        let snapshot = SharedStore.load() ?? .empty
        let now = Date()
        var entries = [LyricsEntry(date: now, snapshot: snapshot)]

        // Pre-schedule one entry per upcoming lyric line so the widget keeps
        // advancing on the Home Screen / CarPlay even while the app is
        // suspended. The app reloads timelines on track / play-state changes.
        if snapshot.isPlaying {
            for index in snapshot.lines.indices {
                guard let date = snapshot.date(forLineAt: index), date > now else { continue }
                entries.append(LyricsEntry(date: date, snapshot: snapshot))
                if entries.count >= 120 { break }
            }
        }

        // 0.2.6: an empty/paused snapshot previously waited 15 minutes
        // before the system asked again, so a widget that loaded before
        // sync started could sit on the placeholder long after the app
        // had saved real lyrics (the app also reloads timelines on
        // publish, but CarPlay may not honour that promptly). Retry
        // sooner while there is nothing to show.
        let hasLyrics = snapshot.track != nil && !snapshot.lines.isEmpty
        let policy: TimelineReloadPolicy
        if snapshot.isPlaying {
            policy = .atEnd
        } else if hasLyrics {
            policy = .after(now.addingTimeInterval(15 * 60))
        } else {
            policy = .after(now.addingTimeInterval(60))
        }
        completion(Timeline(entries: entries, policy: policy))
    }
}

struct LyricsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: LyricsEntry

    private var current: LyricLine? {
        guard let index = entry.snapshot.currentLineIndex(at: entry.date),
              entry.snapshot.lines.indices.contains(index) else { return nil }
        return entry.snapshot.lines[index]
    }
    private var next: LyricLine? {
        guard let index = entry.snapshot.currentLineIndex(at: entry.date),
              entry.snapshot.lines.indices.contains(index + 1) else { return nil }
        return entry.snapshot.lines[index + 1]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let track = entry.snapshot.track {
                Text("\(track.title) · \(track.artist)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let current {
                Text(current.original.isEmpty ? "♪" : current.original)
                    .font(family == .systemSmall ? .headline : .title3.bold())
                    .lineLimit(family == .systemSmall ? 3 : 2)
                    .minimumScaleFactor(0.7)
                if let translation = current.translation {
                    Text(translation)
                        .font(family == .systemSmall ? .subheadline : .headline)
                        .foregroundStyle(.secondary)
                        .lineLimit(family == .systemSmall ? 3 : 2)
                        .minimumScaleFactor(0.7)
                }
                if family != .systemSmall, let next, !next.original.isEmpty {
                    Text(next.original)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            } else {
                Text(entry.snapshot.statusMessage ?? "在 App 搜尋歌曲並開始同步後顯示歌詞")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                // 0.2.6 diagnostic, only in the empty state: how many
                // shared-container candidates this extension can see and
                // whether any snapshot is readable from here. Compare
                // with the app-side numbers in Settings → CarPlay 診斷.
                Text(SharedStore.compactDiagnostic)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct LyricsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LyricsWidget", provider: LyricsTimelineProvider()) { entry in
            LyricsWidgetView(entry: entry)
        }
        .configurationDisplayName("同步歌詞＋翻譯")
        .description("顯示目前唱到的原文與繁體中文翻譯（手動同步或 Spotify 自動模式）。systemSmall 可用於 CarPlay。")
        // systemSmall is what CarPlay renders (iOS 26+); systemMedium is for
        // the iPhone Home Screen.
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
