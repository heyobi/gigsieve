import OfferKit
import ReplayKit
import SwiftUI

struct LiveView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    // iPad and the open iPhone Duo: two columns, so no wide empty margins.
                    if geo.size.width >= 700 {
                        HStack(alignment: .top, spacing: 18) {
                            VStack(spacing: 18) { VerdictCard(); WatchCard() }
                            DemoStrip()
                        }
                        .padding()
                    } else {
                        VStack(spacing: 18) { VerdictCard(); WatchCard(); DemoStrip() }
                            .padding()
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Gigsieve")
        }
    }
}

struct VerdictCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let last = model.last {
                HStack(alignment: .firstTextBaseline) {
                    Text(Theme.word(last.verdict.kind))
                        .font(.system(size: 52, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.color(last.verdict.kind))
                    Spacer()
                    Text(last.offer.pay, format: .currency(code: "USD"))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                }
                HStack(spacing: 16) {
                    Metric(title: "per hour", value: String(format: "$%.0f", last.verdict.netPerHour))
                    if let pm = last.verdict.payPerMile { Metric(title: "per mile", value: String(format: "$%.2f", pm)) }
                    Metric(title: "minutes", value: String(format: "%.0f", last.offer.engagedMinutes))
                    if let mi = last.offer.miles { Metric(title: "miles", value: String(format: "%.1f", mi)) }
                }
                if let floor = last.verdict.prop22Floor {
                    Text(String(format: "Prop 22 guarantee for this trip: about $%.2f plus tips. Paid only if your whole week ends below the guarantee.", floor))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(last.verdict.reasons.prefix(3), id: \.self) { r in
                    Label(r, systemImage: "chevron.right.circle").font(.subheadline).foregroundStyle(.secondary)
                }
                if !last.verdict.usedModel {
                    Text("Free rules. Pro adds hour-by-hour opportunity, Prop 22 week and tip history.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("Waiting for an offer")
                    .font(.title2.weight(.semibold))
                Text("Start watching, then open your delivery app. When an offer appears, you hear TAKE or SKIP. Gigsieve never taps anything for you.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 24).fill(Color(.secondarySystemGroupedBackground)))
        .overlay(RoundedRectangle(cornerRadius: 24)
            .stroke(model.last.map { Theme.color($0.verdict.kind) } ?? .clear, lineWidth: 3))
        .accessibilityElement(children: .combine)
    }
}

struct Metric: View {
    var title: String
    var value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct WatchCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Screen watcher", systemImage: "eye")
                .font(.headline)
            Text("Reads offer cards with on-device text recognition, about once a second, only while you watch. Images never leave this phone. Lock the screen or tap the red indicator to stop.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                WatchControl()
                Spacer()
                Picker("App", selection: $model.activePlatform) {
                    ForEach([Platform.uberEats, .doorDash, .instacart, .grubhub], id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color(.secondarySystemGroupedBackground)))
    }
}

/// iOS 27: capture inside the app. Earlier: the system broadcast picker.
struct WatchControl: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if #available(iOS 27.0, *) {
            VStack(alignment: .leading, spacing: 4) {
                Button { model.toggleInAppWatch() } label: {
                    Label(model.inAppWatching ? "Stop watching" : "Start watching",
                          systemImage: model.inAppWatching ? "stop.circle.fill" : "record.circle")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(model.inAppWatching ? .red : Theme.accent)
                if let e = model.watchError { Text(e).font(.caption).foregroundStyle(.red) }
            }
        } else {
            BroadcastButton().frame(width: 56, height: 56)
            VStack(alignment: .leading) {
                Text("Start watching").font(.subheadline.weight(.semibold))
                Text("Turn the microphone OFF in the sheet.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The system broadcast picker, pre-selected to our watcher extension.
struct BroadcastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
        v.preferredExtension = "com.heyobi.gigsieve.watcher"
        v.showsMicrophoneButton = false
        return v
    }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}

struct DemoStrip: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Try it with sample offers", systemImage: "play.rectangle")
                .font(.headline)
            Text("Made-up offer cards, read by the same text recognition the watcher uses.")
                .font(.footnote).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(SampleCard.all) { card in
                        Button { model.playDemo(card) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(String(format: "$%.2f", card.expected.pay)).font(.headline)
                                Text(card.expected.store).font(.caption).lineLimit(1)
                            }
                            .frame(width: 120, alignment: .leading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 14)
                                .fill(model.demoCard?.id == card.id ? Theme.accent.opacity(0.18) : Color(.tertiarySystemFill)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let card = model.demoCard, let img = CardRenderer.screen(card) {
                HStack(alignment: .top, spacing: 14) {
                    Image(decorative: img, scale: 1)
                        .resizable().scaledToFit()
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.demoBusy ? "Reading…" : "What we read").font(.caption.weight(.semibold))
                        ForEach(model.last?.lines ?? [], id: \.self) { Text($0).font(.caption2.monospaced()) }
                    }
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color(.secondarySystemGroupedBackground)))
    }
}
