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
                        HStack(alignment: .top, spacing: 16) {
                            VStack(spacing: 16) { VerdictCard(); WatchCard() }
                            VStack(spacing: 16) { TodayCard(); LearnedCard(); if !model.inAppWatching { DemoStrip() } }
                        }
                        .padding()
                    } else {
                        VStack(spacing: 16) {
                            VerdictCard(); WatchCard(); TodayCard(); LearnedCard()
                            if !model.inAppWatching { DemoStrip() }
                        }
                        .padding()
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Gigsieve")
            .navigationDestination(isPresented: $model.showNumbers) { NumbersView() }
        }
    }
}

/// The one thing to see: the word, what an hour of this is worth, and what stays in your pocket.
struct VerdictCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let v = model.last?.verdict
        VStack(alignment: .leading, spacing: 14) {
            if let last = model.last, let v {
                HStack {
                    Text(last.offer.isShop == true ? "Shop & deliver" : last.offer.store ?? last.offer.platform.displayName)
                        .lineLimit(1)
                    Spacer()
                    Text((last.offer.isExtra == true ? "+" : "") + last.offer.pay.formatted(.currency(code: "USD"))).monospacedDigit()
                }
                .font(.subheadline.weight(.semibold)).opacity(0.85)
                Text(Theme.word(v.kind))
                    .font(.system(size: 60, weight: .black, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "$%.0f", v.netPerHour))
                        .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(last.offer.platform == .amazonFlex ? "an hour, before gas" : "an hour, after car costs").font(.subheadline).opacity(0.85)
                }
                HStack(spacing: 10) {
                    if let k = v.keep { Chip(icon: "wallet.bifold", text: String(format: k > last.offer.pay && last.offer.isExtra != true ? "Worth $%.2f" : "Keep $%.2f", k)) }
                    Chip(icon: "clock", text: time(last.offer, v))
                    if v.compare == nil, let mi = last.offer.miles { Chip(icon: "road.lanes", text: String(format: "%.1f mi", mi)) }
                }
                if model.plan == .pro, let lines = v.compare { CompareLines(lines: lines) }
                VStack(alignment: .leading, spacing: 6) {
                    // The chips above already say what stays and how long it takes.
                    ForEach(v.reasons.filter { !$0.hasPrefix("You keep") }.prefix(3), id: \.self) { Text($0) }
                    if let floor = v.prop22Floor, !v.reasons.contains(where: { $0.contains("Prop 22") }) {
                        Text(String(format: "Prop 22 guarantee: about $%.0f plus tips, if your week ends below it", floor))
                    }
                }
                .font(.footnote).opacity(0.9)
            } else {
                Image(systemName: model.eyeOpen ? "eye.fill" : "eye.slash.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(model.eyeOpen ? "Watching for offers" : "Know before you accept")
                    .font(.system(.title, design: .rounded, weight: .bold))
                Text(model.eyeOpen ? (model.activePlatform == .amazonFlex ? "Keep refreshing as usual. You will hear it when a good block shows up."
                                      : "Go to your delivery app. You will hear the answer when an offer comes in.")
                     : "Gigsieve reads each offer and tells you what it is really worth per hour, after your car costs.")
                    .font(.subheadline).opacity(0.9)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(Theme.gradient(v?.kind), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .animation(.snappy, value: v)
        .accessibilityElement(children: .combine)
    }

    /// A block's own length; for single orders the time we expect it to really take.
    private func time(_ o: Offer, _ v: Verdict) -> String {
        guard o.platform == .amazonFlex else { return String(format: "%.0f min", v.realMinutes ?? o.engagedMinutes) }
        let h = o.engagedMinutes / 60
        return h < 1 ? String(format: "%.0f min", o.engagedMinutes) : "\(h.formatted(.number.precision(.fractionLength(0...2)))) h"
    }
}

/// The extra order next to the one it is added to.
private struct CompareLines: View {
    var lines: [Verdict.Line]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            ForEach(lines, id: \.title) { l in
                GridRow {
                    Text(l.title).frame(maxWidth: .infinity, alignment: .leading)
                    Text(l.pay, format: .currency(code: "USD")).gridColumnAlignment(.trailing)
                    Text(String(format: "%.0f min", l.minutes)).gridColumnAlignment(.trailing)
                    Text(String(format: "$%.0f/h", l.perHour)).gridColumnAlignment(.trailing)
                }
                .fontWeight(l.title == lines.last?.title ? .bold : .regular)
            }
        }
        .font(.footnote).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        .padding(12)
        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct Chip: View {
    var icon: String
    var text: String
    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.white.opacity(0.18), in: Capsule())
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct WatchCard: View {
    @EnvironmentObject var model: AppModel
    @State private var stats: Shared.WatcherStats?

    var body: some View {
        Card {
            HStack {
                Label(title, systemImage: model.eyeOpen ? "eye.fill" : "eye.slash")
                    .font(.headline)
                    .foregroundStyle(model.eyeOpen ? Theme.accent : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                Spacer()
                Picker("App", selection: $model.activePlatform) {
                    ForEach([Platform.uberEats, .doorDash, .instacart, .grubhub, .amazonFlex], id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu)
            }
            WatchControl()
            if let line = battery {
                Label(line, systemImage: "battery.75percent").font(.footnote).foregroundStyle(.secondary)
            }
            Text("For a break, close the eye instead of ending: opening it again needs no permission for two hours.")
                .font(.footnote).foregroundStyle(.secondary)
            DisclosureGroup("Start it from anywhere") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("**Lock Screen:** hold the Lock Screen, Customize, remove the flashlight or camera, add the Gigsieve eye.")
                    Text("**Control Center:** hold an empty spot, Add a Control, Gigsieve.")
                    Text("**Back Tap:** Settings, Accessibility, Touch, Back Tap, then the shortcut Start watching.")
                    Text("**By itself:** Shortcuts, Automation, App, your delivery app, Run Immediately, then Start watching.")
                    Text("iOS still asks what to share each time watching starts. No app can skip that.")
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
            .font(.footnote).tint(.secondary)
        }
        .task {
            while !Task.isCancelled {
                stats = Shared.loadStats()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private var title: String {
        model.eyeOpen ? "Watching" : model.inAppWatching ? "Eye closed" : "Not watching"
    }

    /// Plain numbers from this phone. The battery figure is the whole phone, so our own share is shown next to it.
    private var battery: String? {
        guard let s = stats, let perHour = s.batteryPerHour else { return nil }
        let busy = String(format: "Gigsieve was reading %.0f%% of the time", s.readingShare * 100)
        return perHour <= 0 ? "Charging. \(busy)."
            : String(format: "Whole phone: %.0f%% an hour, with maps and your delivery app. ", perHour) + busy + "."
    }
}

/// iOS 27: capture inside the app. Earlier: the system broadcast picker.
struct WatchControl: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if #available(iOS 27.0, *) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button { model.setEye(!model.eyeOpen) } label: {
                        Label(model.eyeOpen ? "Close the eye" : model.inAppWatching ? "Open the eye" : "Start watching",
                              systemImage: model.eyeOpen ? "eye.slash" : "eye")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(model.eyeOpen ? Color(.systemGray) : Theme.accent)
                    if model.inAppWatching {
                        Button { model.toggleInAppWatch() } label: {
                            Text("End").font(.headline).padding(.vertical, 8)
                        }
                        .buttonStyle(.bordered).tint(.red)
                    }
                }
                .buttonBorderShape(.capsule)
                if let e = model.watchError { Text(e).font(.caption).foregroundStyle(.red) }
            }
        } else {
            HStack {
                BroadcastButton().frame(width: 56, height: 56)
                VStack(alignment: .leading) {
                    Text("Start watching").font(.subheadline.weight(.semibold))
                    Text("Turn the microphone OFF in the sheet.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The difference it makes, in the driver's own numbers.
struct TodayCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let t = model.today
        Card {
            Text("Today").font(.headline)
            if t.checked == 0 {
                Text("Your first offers will show here: what the good ones pay per hour, and what you avoided.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top) {
                    Big(value: t.takePerHour.map { String(format: "$%.0f/h", $0) } ?? "–", label: "TAKE offers", color: Theme.take)
                    Spacer()
                    Big(value: t.skipPerHour.map { String(format: "$%.0f/h", $0) } ?? "–", label: "SKIP offers", color: Theme.skip)
                    Spacer()
                    Big(value: "\(t.skipped) of \(t.checked)", label: "worth skipping", color: .primary)
                }
                Text("Average of today's offers, after car costs and before waiting time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private struct Big: View {
        var value: String, label: String, color: Color
        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit().foregroundStyle(color)
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Pro: what the verdicts know about this driver that no fixed rule can.
struct LearnedCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let group = model.activePlatform.prop22Group
        Card {
            HStack {
                Text("Learned from you").font(.headline)
                Spacer()
                Text("PRO").font(.caption2.weight(.heavy)).padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(.white).background(Theme.gradient(nil), in: Capsule())
            }
            if model.plan == .pro {
                row("cart", "Shopping orders", model.ledger.pace(shop: true).map { time($0) } ?? "learns after 3 trips")
                row("car", "Other deliveries", model.ledger.pace(shop: false).map { time($0) } ?? "learns after 3 trips")
                if model.profile.prop22, model.activePlatform != .amazonFlex {
                    row("shield.lefthalf.filled", "Prop 22 week", week(group))
                }
                Button { model.showNumbers = true } label: {
                    HStack {
                        Label("Last shift, best hours, stores", systemImage: "chart.bar")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .tint(Theme.accent)
                Text("Open your finished trips in the delivery app while the eye is open. Everything stays on this phone.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Pro remembers how long each store really takes, shows what every shift paid you per hour, and learns your best hours.\(model.profile.prop22 ? " It follows your Prop 22 week too." : "")")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("See Pro") { model.showPro = true }.font(.subheadline.weight(.semibold)).tint(Theme.accent)
            }
        }
    }

    private func time(_ p: (factor: Double, trips: Int)) -> String {
        let d = (p.factor - 1) * 100
        return abs(d) < 5 ? "as shown (\(p.trips) trips)" : String(format: "%.0f%% %@ (%d trips)", abs(d), d > 0 ? "longer" : "faster", p.trips)
    }

    private func week(_ group: String) -> String {
        switch model.profile.weekMode ?? .auto {
        case .below: return "below, set by you"
        case .above: return "above, set by you"
        case .auto:
            guard model.hasForecast(group) else { return "needs your trips" }
            return model.regime(for: group).probabilityRegimeA >= 0.5 ? "likely below" : "likely above"
        }
    }

    private func row(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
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
