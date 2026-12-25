import OfferKit
import SwiftUI

/// Per Prop 22 platform: where this week stands against the floor, and whether it is likely to end there.
struct WeekView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if model.showingSample {
                    Section {
                        Label("Sample data, not your earnings", systemImage: "info.circle")
                        Button("Hide sample data") { model.hideSample() }
                    }
                } else if model.ledger.deliveries.isEmpty {
                    Section {
                        Text("Nothing read yet. With the eye open, open Earnings in your driver app and scroll through your activity. Gigsieve reads every order on this phone. Reading a page twice changes nothing.")
                            .foregroundStyle(.secondary)
                        Button("Show sample data") { model.showSample() }
                    }
                }
                ForEach([("uber", Platform.neutralNames ? "Deliveries" : "Uber & Uber Eats"), ("doorDash", "DoorDash")], id: \.0) { group, title in
                    if model.hasWeek(group) { PlatformWeek(group: group, title: title) }
                }
                if model.hasWeek("amazonFlex") { FlexWeek() }
                if model.profile.prop22 { Section {
                    Text(String(format: "Floor = engaged hours × 120%% of the pickup city's minimum wage + engaged miles × $%.2f (%@). Tips don't count toward it. Gigsieve never suggests stretching a delivery: estimates use the app's expected times.", Prop22Table.at(Date()).perMile, String(Prop22Table.at(Date()).year)))
                        .font(.footnote).foregroundStyle(.secondary)
                } header: { Text("How this works") } }
            }
            .navigationTitle("This week")
            .navigationDestination(isPresented: $model.showOrders) { OrdersView(group: "uber") }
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
            if let c = model.ledger.coverage(group: group, weekOf: Date()) { CoverageRow(paid: c.paid, missing: c.missing) }
            if !model.profile.prop22 {
                if week.engagedHours > 0 {
                    let keep = week.nonTipPay + week.tips - week.engagedMiles * model.profile.costPerMile
                    LabeledContent("Per hour on orders, after car costs", value: String(format: "$%.0f/h", keep / week.engagedHours)).font(.headline)
                }
            } else if model.hasForecast(group) { HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(regimeA ? "Below the floor" : "Above the floor")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(regimeA ? Theme.close : Theme.take)
                    Text(regimeA
                         ? String(format: "About %.0f%% likely to stay there. Time and miles earn; base pay barely matters.", min(95, max(5, f.probabilityRegimeA * 100)))
                         : String(format: "About %.0f%% likely to end below. Judge offers by $/hour.", min(95, max(5, f.probabilityRegimeA * 100))))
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
            if model.profile.prop22 { LabeledContent("Floor so far", value: week.floor, format: .currency(code: "USD")) }
            if missing.isEmpty { LabeledContent("Base + promo so far", value: week.nonTipPay, format: .currency(code: "USD")) }
            LabeledContent(model.profile.prop22 ? "Tips (not counted)" : "Tips", value: week.tips, format: .currency(code: "USD"))
            LabeledContent("Engaged", value: String(format: "%.1f h · %.0f mi · %d deliveries", week.engagedHours, week.engagedMiles, week.deliveries))
            if model.profile.prop22, missing.isEmpty, week.gapToFloor > 0 {
                LabeledContent("Expected top-up now", value: week.gapToFloor, format: .currency(code: "USD"))
            }
            if week.adjustment > 0 { LabeledContent("Prop 22 payments received", value: week.adjustment, format: .currency(code: "USD")) }
            if week.deliveries > 0 { NavigationLink("Orders, one by one") { OrdersView(group: group) } }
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

/// How much of what the platform paid has been read order by order.
struct CoverageRow: View {
    var paid: Double
    var missing: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if missing < 0.5 {
                Label("Whole week read", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Theme.take)
            } else {
                Text("\(missing, format: .currency(code: "USD")) not read yet").font(.headline)
                Text("Open Earnings, then Activity, and scroll down slowly with the eye open.").font(.subheadline).foregroundStyle(.secondary)
            }
            ProgressView(value: max(0, paid - missing), total: max(paid, 1)).tint(Theme.accent)
            Text("\(paid - missing, format: .currency(code: "USD")) of \(paid, format: .currency(code: "USD")) this week")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// What each order really came to: time against the card's promise, pay per hour after the car, and the guarantee.
struct OrdersView: View {
    @EnvironmentObject var model: AppModel
    var group: String

    var body: some View {
        let start = Ledger.weekStart(Date())
        let orders = model.ledger.deliveries.filter { $0.platform.prop22Group == group && $0.completedAt >= start }.reversed()
        List(Array(orders), id: \.completedAt) { OrderRow(d: $0) }
            .navigationTitle("Orders this week")
    }
}

struct OrderRow: View {
    @EnvironmentObject var model: AppModel
    var d: Delivery

    var body: some View {
        let hours = max(d.engagedMinutes, 1) / 60
        let perHour = (d.total - d.engagedMiles * model.profile.costPerMile) / hours
        let guarantee = Prop22Table.at(d.completedAt).floor(engagedHours: hours, engagedMiles: d.engagedMiles, city: d.pickupCity)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(d.store ?? (d.isShop == true ? "Shopping order" : "Delivery")).font(.headline).lineLimit(1)
                Spacer()
                Text(d.total, format: .currency(code: "USD")).font(.headline).monospacedDigit()
            }
            HStack {
                Text(d.completedAt, format: .dateTime.weekday().hour().minute())
                Text(String(format: "%.0f min, %.1f mi", d.engagedMinutes, d.engagedMiles))
                Spacer()
                Text(String(format: "$%.0f/h", perHour)).fontWeight(.semibold)
                    .foregroundStyle(perHour >= ValueModel.blockBar(model.profile) ? Theme.take : Theme.skip)
            }
            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            if let shown = d.shownMinutes, abs(d.engagedMinutes - shown) >= 3 {
                Label(String(format: "Card said %.0f min, it took %.0f", shown, d.engagedMinutes), systemImage: "clock")
                    .font(.caption).foregroundStyle(d.engagedMinutes > shown ? Theme.close : Theme.take)
            }
            if d.tipUnknown == true {
                Label("Tip not seen yet", systemImage: "questionmark.circle").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(d.tip > 0 ? "Tip \(d.tip, format: .currency(code: "USD"))" : "No tip").font(.caption).foregroundStyle(.secondary)
                let least = Region.seattleMinimum(minutes: d.engagedMinutes, miles: d.engagedMiles, at: d.completedAt)
                if model.profile.payRule == .seattle, least - d.base - d.promo > 0.5 {
                    Text("About \(least - d.base - d.promo, format: .currency(code: "USD")) under Seattle's minimum for this order, by the app's own minutes and miles.")
                        .font(.caption).foregroundStyle(Theme.close)
                }
                if model.profile.prop22, guarantee - d.base - d.promo > 0.5 {
                    Text("Paid \(guarantee - d.base - d.promo, format: .currency(code: "USD")) under its Prop 22 guarantee. The week as a whole decides the top-up.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// Amazon Flex pays by the block: no Prop 22, and the page shows no miles.
struct FlexWeek: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let t = model.ledger.weekTotals(group: "amazonFlex", weekOf: Date())
        Section {
            LabeledContent("Blocks", value: String(format: "%d, %.1f h", t.deliveries, t.engagedHours))
            LabeledContent("Pay", value: t.nonTipPay + t.tips + t.extra, format: .currency(code: "USD"))
            if t.extra > 0 { LabeledContent("Of it corrections", value: t.extra, format: .currency(code: "USD")) }
            if t.engagedHours > 0 { LabeledContent("Per block hour", value: String(format: "$%.0f/h", (t.nonTipPay + t.tips) / t.engagedHours)) }
        } header: { Text(Platform.amazonFlex.displayName) } footer: { Text("Block hours as scheduled, before car costs: the earnings page shows no miles.") }
    }
}
