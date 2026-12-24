import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct GigsieveWidgets: WidgetBundle {
    var body: some Widget {
        VerdictLiveActivity()
        EyeControl()
    }
}

/// Control Center, Lock Screen and Action button: open or close the eye without opening the app.
struct EyeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.heyobi.gigsieve.eye") {
            ControlWidgetButton(action: FlipEyeIntent()) { Label("Gigsieve eye", systemImage: "eye") }
        }
        .displayName("Watch for offers")
        .description("Opens or closes Gigsieve's eye.")
    }
}

struct VerdictLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VerdictActivity.self) { context in
            let s = context.isStale ? .stopped : context.state
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text(s.word).font(.title.weight(.heavy)).foregroundStyle(s.color)
                    Spacer()
                    Numbers(state: s)
                }
                Text(s.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                PanelButtons(state: s)
            }
            .padding()
        } dynamicIsland: { context in
            let s = context.isStale ? .stopped : context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(s.word).font(.title2.weight(.heavy)).foregroundStyle(s.color)
                }
                DynamicIslandExpandedRegion(.trailing) { Numbers(state: s) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(s.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        PanelButtons(state: s)
                    }
                }
            } compactLeading: {
                Image(systemName: s.symbol).foregroundStyle(s.color)
            } compactTrailing: {
                Text(s.isVerdict ? s.word : "").font(.caption.weight(.heavy)).foregroundStyle(s.color)
            } minimal: {
                Image(systemName: s.symbol).foregroundStyle(s.color)
            }
        }
    }
}

/// Everything a driver needs during a shift, without opening the app.
struct PanelButtons: View {
    var state: VerdictActivity.ContentState
    var body: some View {
        HStack(spacing: 10) {
            EyeButton(state: state)
            if state.kind != .stopped, let p = state.platform, !p.isEmpty {
                Button(intent: SwitchPlatformIntent()) {
                    Label(p, systemImage: "arrow.left.arrow.right").font(.caption.weight(.semibold)).lineLimit(1)
                }
                .buttonBorderShape(.capsule)
                .tint(.gray)
                .accessibilityLabel("Reading \(p). Switch delivery app")
            }
            Spacer(minLength: 0)
            Button(intent: StopWatchingIntent()) {
                Image(systemName: "xmark").font(.body.weight(.semibold))
            }
            .buttonBorderShape(.circle)
            .tint(.red)
            .accessibilityLabel("Stop watching and close this panel")
        }
    }
}

/// Tap to close or open the eye, right where the verdict is.
struct EyeButton: View {
    var state: VerdictActivity.ContentState
    var body: some View {
        let open = state.isOpen
        Button(intent: SetEyeIntent(value: !open)) {
            Image(systemName: open ? "eye.fill" : "eye.slash.fill").font(.body.weight(.semibold))
        }
        .buttonBorderShape(.circle)
        .tint(open ? .teal : .gray)
        .accessibilityLabel(open ? "Close the eye" : "Open the eye")
    }
}

struct Numbers: View {
    var state: VerdictActivity.ContentState
    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let h = state.perHour { Text(String(format: "$%.0f/h", h)).font(.title3.weight(.bold)) }
            if let p = state.pay { Text(p, format: .currency(code: "USD")).font(.caption).foregroundStyle(.secondary) }
            if let f = state.prop22Floor { Text(String(format: "Prop 22: $%.0f + tips", f)).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

extension VerdictActivity.ContentState {
    var isOpen: Bool { kind != .paused && kind != .stopped }
    var isVerdict: Bool { [.take, .skip, .close].contains(kind) }
    var word: String {
        switch kind {
        case .waiting: return "Watching"
        case .paused: return "Eye closed"
        case .stopped: return "Not watching"
        case .take: return "TAKE"
        case .skip: return "SKIP"
        case .close: return "CLOSE"
        }
    }
    var symbol: String {
        switch kind {
        case .waiting: return "eye.fill"
        case .paused, .stopped: return "eye.slash.fill"
        case .take: return "checkmark.circle.fill"
        case .skip: return "xmark.circle.fill"
        case .close: return "equal.circle.fill"
        }
    }
    var color: Color {
        switch kind {
        case .waiting: return .teal
        case .paused, .stopped: return .secondary
        case .take: return .green
        case .skip: return .red
        case .close: return .orange
        }
    }
}
