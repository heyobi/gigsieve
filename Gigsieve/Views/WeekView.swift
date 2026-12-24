import OfferKit
import SwiftUI

/// Per Prop 22 platform: where this week stands against the floor, and whether it is likely to end there.
struct WeekView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if !model.profile.prop22 {
                    Text("Prop 22 tracking is off in Settings. Turn it on if you drive in California.")
                        .foregroundStyle(.secondary)
                }
                if model.showingSample {
                    Section {
                        Label("Sample data, not your earnings", systemImage: "info.circle")
                        Button("Hide sample data") { model.hideSample() }
                    }
                } else if model.ledger.deliveries.isEmpty {
                    Section {
                        Text("No trips yet. Start watching, open your finished trips in the driver app one by one and scroll down to the tip. Gigsieve reads them on this phone and works out your week.")
                            .foregroundStyle(.secondary)
                        Button("Show sample data") { model.showSample() }
                    }
                }
                if !model.ledger.deliveries.isEmpty { ForEach([("uber", "Uber & Uber Eats"), ("doorDash", "DoorDash")], id: \.0) { group, title in
                    PlatformWeek(group: group, title: title)
                } }
                Section {
                    Text("Floor = engaged hours × 120% of the pickup city's minimum wage + engaged miles × $0.37 (2026). Tips don't count toward it. Gigsieve never suggests stretching a delivery: estimates use the app's expected times.")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: { Text("How this works") }
            }
            .navigationTitle("This week")
        }
    }
}

struct PlatformWeek: View {
    @EnvironmentObject var model: AppModel
    var group: String
    var title: String

    var body: some View {
        let week = model.ledger.weekTotals(group: group, weekOf: Date())
        let f = model.regime(for: group)
        let regimeA = f.probabilityRegimeA >= 0.5
        let missing = model.tripsMissingTip(group)
        Section {
            if model.hasForecast(group) { HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(regimeA ? "Below the floor" : "Above the floor")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(regimeA ? Theme.close : Theme.take)
                    Text(regimeA
                         ? String(format: "%.0f%% likely to stay there. Time and miles earn; base pay barely matters.", f.probabilityRegimeA * 100)
                         : String(format: "%.0f%% likely to end below. Judge offers by $/hour.", f.probabilityRegimeA * 100))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Gauge(value: min(1, week.nonTipPay / max(week.floor, 1))) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity).tint(regimeA ? Theme.close : Theme.take)
            } } else if !missing.isEmpty {
                Text("Some tips are missing, so the week can't be judged yet. Open those trips and scroll to the tip, or type it here (0 if there was none).")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach(missing, id: \.completedAt) { TipRow(trip: $0) }
            } else {
                Text("No trips read for this platform yet.").foregroundStyle(.secondary)
            }
            LabeledContent("Floor so far", value: week.floor, format: .currency(code: "USD"))
            if missing.isEmpty { LabeledContent("Base + promo so far", value: week.nonTipPay, format: .currency(code: "USD")) }
            LabeledContent("Tips (not counted)", value: week.tips, format: .currency(code: "USD"))
            LabeledContent("Engaged", value: String(format: "%.1f h · %.0f mi · %d deliveries", week.engagedHours, week.engagedMiles, week.deliveries))
            if missing.isEmpty, week.gapToFloor > 0 {
                LabeledContent("Expected top-up now", value: week.gapToFloor, format: .currency(code: "USD"))
            }
        } header: { Text(title) }
    }
}

/// Lets the driver type a tip that was never on screen.
struct TipRow: View {
    @EnvironmentObject var model: AppModel
    var trip: Delivery
    @State private var tip: Double?

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(trip.total, format: .currency(code: "USD"))
                Text(trip.completedAt, format: .dateTime.weekday().hour().minute()).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            TextField("Tip", value: $tip, format: .number).keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing).frame(width: 80)
            Button("Save") { if let tip { model.setTip(tip, for: trip) } }
                .buttonStyle(.bordered).disabled(tip.map { $0 < 0 || $0 > trip.total } ?? true)
        }
    }
}
