import ActivityKit
import SwiftUI
import WidgetKit

@main
struct GigsieveWidgets: WidgetBundle {
    var body: some Widget { VerdictLiveActivity() }
}

struct VerdictLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VerdictActivity.self) { context in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.word).font(.title.weight(.heavy)).foregroundStyle(context.state.color)
                    Text(context.state.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Numbers(state: context.state)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.word).font(.title2.weight(.heavy)).foregroundStyle(context.state.color)
                }
                DynamicIslandExpandedRegion(.trailing) { Numbers(state: context.state) }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: context.state.symbol).foregroundStyle(context.state.color)
            } compactTrailing: {
                Text(context.state.kind == .waiting ? "" : context.state.word)
                    .font(.caption.weight(.heavy)).foregroundStyle(context.state.color)
            } minimal: {
                Image(systemName: context.state.symbol).foregroundStyle(context.state.color)
            }
        }
    }
}

struct Numbers: View {
    var state: VerdictActivity.ContentState
    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let p = state.pay { Text(p, format: .currency(code: "USD")).font(.title3.weight(.bold)) }
            if let f = state.prop22Floor { Text(String(format: "Prop 22: $%.0f + tips", f)).font(.caption2).foregroundStyle(.secondary) }
            if let h = state.perHour { Text(String(format: "$%.0f/h", h)).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

extension VerdictActivity.ContentState {
    var word: String {
        switch kind {
        case .waiting: return "Watching"
        case .take: return "TAKE"
        case .skip: return "SKIP"
        case .close: return "CLOSE"
        }
    }
    var symbol: String {
        switch kind {
        case .waiting: return "eye"
        case .take: return "checkmark.circle.fill"
        case .skip: return "xmark.circle.fill"
        case .close: return "equal.circle.fill"
        }
    }
    var color: Color {
        switch kind {
        case .waiting: return .secondary
        case .take: return .green
        case .skip: return .red
        case .close: return .orange
        }
    }
}
