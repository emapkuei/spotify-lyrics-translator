import ActivityKit
import SwiftUI
import WidgetKit

struct LyricsLiveActivityView: View {
    @Environment(\.activityFamily) private var activityFamily
    var context: ActivityViewContext<LyricsActivityAttributes>

    var body: some View {
        // `.small` is the family CarPlay Dashboard (and Apple Watch Smart
        // Stack) uses; keep it to the current line + translation.
        if activityFamily == .small {
            VStack(alignment: .leading, spacing: 2) {
                Text(context.state.original)
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let translation = context.state.translation {
                    Text(translation)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(context.attributes.trackTitle) · \(context.attributes.artist)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(context.state.original)
                    .font(.title3.bold())
                    .lineLimit(2)
                if let translation = context.state.translation {
                    Text(translation)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let next = context.state.nextOriginal, !next.isEmpty {
                    Text(next)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}

struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsActivityAttributes.self) { context in
            LyricsLiveActivityView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.state.original)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        if let translation = context.state.translation {
                            Text(translation)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "music.note" : "pause.fill")
            } compactTrailing: {
                Text(context.state.original)
                    .font(.caption)
                    .lineLimit(1)
                    .frame(maxWidth: 90)
            } minimal: {
                Image(systemName: "music.note")
            }
        }
        // Enables the custom small presentation on CarPlay Dashboard.
        .supplementalActivityFamilies([.small])
    }
}
