import ActivityKit
import SwiftUI
import WidgetKit

@main
struct CardSenseWidgetBundle: WidgetBundle {
    var body: some Widget {
        CardSuggestionLiveActivity()
    }
}

struct CardSuggestionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CardSuggestionAttributes.self) { context in
            LockScreenSuggestionView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(HandoffLink.url(merchantID: context.attributes.merchantID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CardChip(hex: context.state.colorHex, size: 44)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Image(systemName: context.attributes.categorySymbol)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text("Use \(context.state.cardName)").font(.headline).lineLimit(1)
                        Text("at \(context.attributes.merchantName)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.state.reason).font(.subheadline).lineLimit(2)
                        Spacer()
                        Text("Pay ›").font(.subheadline.bold()).foregroundStyle(.green)
                    }
                }
            } compactLeading: {
                CardChip(hex: context.state.colorHex, size: 22)
            } compactTrailing: {
                Text(context.state.cardName).font(.caption2.bold()).lineLimit(1).frame(maxWidth: 64)
            } minimal: {
                CardChip(hex: context.state.colorHex, size: 20)
            }
            .widgetURL(HandoffLink.url(merchantID: context.attributes.merchantID))
        }
    }
}

struct LockScreenSuggestionView: View {
    let context: ActivityViewContext<CardSuggestionAttributes>

    var body: some View {
        HStack(spacing: 14) {
            CardChip(hex: context.state.colorHex, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(context.attributes.merchantName).font(.caption).foregroundStyle(.white.opacity(0.7))
                Text("Use \(context.state.cardName)\(context.state.last4.map { " ••\($0)" } ?? "")")
                    .font(.headline).foregroundStyle(.white)
                Text(context.state.reason).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
            }
            Spacer()
        }
        .padding()
    }
}

struct CardChip: View {
    let hex: String
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.15, style: .continuous)
            .fill(Color(hex: hex))
            .frame(width: size, height: size / 1.586)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.15, style: .continuous)
                    .stroke(.white.opacity(0.35), lineWidth: 1)
            )
    }
}
