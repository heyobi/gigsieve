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
                MarkRow(state: s)
                Reason(state: s)
                PanelButtons(state: s)
            }
            .padding()
        } dynamicIsland: { context in
            let s = context.isStale ? .stopped : context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(s.word).font(.title2.weight(.heavy)).foregroundStyle(s.color).lineLimit(1).minimumScaleFactor(0.6)
                }
                DynamicIslandExpandedRegion(.trailing) { Numbers(state: s) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        MarkRow(state: s)
                        Reason(state: s)
                        PanelButtons(state: s)
                    }
                }
            } compactLeading: {
                EyeAnswer(state: s)
            } compactTrailing: {
                Text(s.isVerdict ? s.word : "").font(.caption.weight(.heavy)).foregroundStyle(s.color)
            } minimal: {
                Image(systemName: (s.answer ?? s.kind).symbol).foregroundStyle(s.color)
            }
        }
    }
}

/// The list at a glance, in the order of the screen: a cross to skip, a check to take. The shapes differ, not only the
/// colours. One line high, because iOS cuts off everything beyond the island's 160 points.
struct MarkRow: View {
    var state: VerdictActivity.ContentState
    var body: some View {
        if let marks = state.marks {
            let shown = Array(marks.prefix(10))
            HStack(spacing: 5) {
                ForEach(shown.indices, id: \.self) { i in
                    HStack(spacing: 1) {
                        Image(systemName: shown[i].symbol).font(.body.weight(.bold))
                        // Only what is worth a look needs its number.
                        if shown.count > 1, shown[i] != .skip { Text("\(i + 1)").font(.caption.weight(.heavy)) }
                    }
                    .foregroundStyle(shown[i].color)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(shown.indices.map { "\($0 + 1) \(shown[$0].spoken)" }.joined(separator: ", "))
        }
    }
}

/// Small island: the eye with the answer right beside it. iOS hides the other side of the island while the screen is
/// being watched. Up to three marks fit; more become "✓ 3" (the third is good) or "✕ 10" (none of ten is).
struct EyeAnswer: View {
    var state: VerdictActivity.ContentState
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: state.isOpen ? "eye.fill" : "eye.slash.fill").foregroundStyle(state.isOpen ? .teal : .secondary)
            if let marks = state.marks, let best = state.answer {
                if marks.count <= 3 {
                    HStack(spacing: 1) {
                        ForEach(marks.indices, id: \.self) { i in Image(systemName: marks[i].symbol).foregroundStyle(marks[i].color) }
                    }
                } else {
                    HStack(spacing: 1) {
                        Image(systemName: best.symbol)
                        Text("\(best == .skip ? marks.count : (marks.firstIndex(of: best) ?? 0) + 1)")
                    }
                    .foregroundStyle(best.color)
                }
            } else if let k = state.answer {
                Image(systemName: k.symbol).foregroundStyle(k.color)
            }
        }
        .font(.caption.weight(.heavy))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.marks.map { m in m.indices.map { "\($0 + 1) \(m[$0].spoken)" }.joined(separator: ", ") }
            ?? state.answer?.spoken ?? (state.isOpen ? "Watching" : "Eye closed"))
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

/// Why. Left out where the marks already say it: there is no room for both beside the numbers.
struct Reason: View {
    var state: VerdictActivity.ContentState
    var body: some View {
        if !(state.isVerdict && state.marks != nil) {
            Text(state.reason).font(.caption).foregroundStyle(.secondary)
                .lineLimit(state.marks == nil && state.prop22Floor == nil ? 2 : 1).minimumScaleFactor(0.8)
        }
    }
}

struct Numbers: View {
    var state: VerdictActivity.ContentState
    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let h = state.perHour { Text(String(format: "$%.0f/h", h)).font(.title3.weight(.bold)) }
            if let p = state.pay { Text((state.extra == true ? "+" : "") + p.formatted(.currency(code: "USD"))).font(.caption).foregroundStyle(.secondary) }
            if let f = state.prop22Floor { Text(String(format: "Prop 22: $%.0f + tips", f)).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

extension VerdictActivity.ContentState {
    var isOpen: Bool { kind != .paused && kind != .stopped }
    var isVerdict: Bool { [.take, .skip, .close].contains(kind) }
    /// The answer on show: of one offer, or the best one on a list.
    var answer: VerdictActivity.ContentState.Kind? {
        if isVerdict { return kind }
        guard kind == .waiting, let marks, !marks.isEmpty else { return nil }
        return marks.contains(.take) ? .take : marks.contains(.close) ? .close : .skip
    }
    var word: String {
        switch kind {
        case .waiting:
            guard let marks, let a = answer else { return "Watching" }
            if a == .skip { return marks.count > 1 ? "SKIP ALL" : "SKIP" }
            let place = marks.count > 1 ? " \((marks.firstIndex(of: a) ?? 0) + 1)" : ""
            return (a == .take ? "TAKE" : "CLOSE") + place
        case .paused: return "Eye closed"
        case .stopped: return "Not watching"
        case .take: return "TAKE"
        case .skip: return "SKIP"
        case .close: return "CLOSE"
        }
    }
    var color: Color { (answer ?? kind).color }
}

extension VerdictActivity.ContentState.Kind {
    var spoken: String { self == .take ? "take" : self == .skip ? "skip" : "close call" }
    var symbol: String {
        switch self {
        case .waiting: return "eye.fill"
        case .paused, .stopped: return "eye.slash.fill"
        case .take: return "checkmark.circle.fill"
        case .skip: return "xmark.circle.fill"
        case .close: return "equal.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .waiting: return .teal
        case .paused, .stopped: return .secondary
        case .take: return .green
        case .skip: return .red
        case .close: return .orange
        }
    }
}
