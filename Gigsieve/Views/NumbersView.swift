import OfferKit
import SwiftUI

/// Pro: the driver's own numbers. The last shift, the best hours and what each store has been like.
struct NumbersView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let cost = model.profile.costPerMile
        let stores = model.ledger.stores(costPerMile: cost)
        let hours = OpportunityModel.build(from: model.ledger, costPerMile: cost).bestHours()
        List {
            if model.showingSample { Label("Sample data, not your earnings", systemImage: "info.circle") }
            Section {
                if let s = model.ledger.lastShift(costPerMile: cost) { ShiftRows(s: s) } else {
                    Text("Starts with your next shift: from opening the eye to ending it.").foregroundStyle(.secondary)
                }
            } header: { Text("Last shift") } footer: {
                Text("From the orders Gigsieve has read. Open Earnings, then Activity, and scroll through the day with the eye open. Amazon Flex blocks are on the Week page.")
            }
            Section {
                if hours.isEmpty {
                    Text("Shown once Gigsieve has seen the same hour on two days, with the orders you did.").foregroundStyle(.secondary)
                }
                ForEach(hours, id: \.hour) { h in
                    LabeledContent(Self.hour(h.hour), value: String(format: "$%.0f/h", h.perHour))
                }
            } header: { Text("Your best hours") } footer: {
                if !hours.isEmpty { Text("After car costs, with the waiting in between counted.") }
            }
            Section {
                if stores.isEmpty { Text("Stores show up here after their orders were read.").foregroundStyle(.secondary) }
                ForEach(stores.prefix(30)) { StoreRow(s: $0) }
            } header: { Text("Stores") } footer: {
                if !stores.isEmpty { Text("Only the last five orders count for the waiting time, so a store that gets better is not held to its past.") }
            }
        }
        .monospacedDigit()
        .navigationTitle("Your numbers")
    }

    static func hour(_ h: Int) -> String {
        func at(_ h: Int) -> Date { Calendar.current.date(bySettingHour: h % 24, minute: 0, second: 0, of: Date()) ?? Date() }
        return "\(at(h).formatted(date: .omitted, time: .shortened)) to \(at(h + 1).formatted(date: .omitted, time: .shortened))"
    }
}

private struct ShiftRows: View {
    var s: Shift
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(s.perHour.map { String(format: "$%.0f an hour", $0) } ?? "No orders read yet")
                .font(.system(.title, design: .rounded, weight: .bold))
            Text("\(s.start.formatted(.dateTime.weekday().hour().minute())) to \(s.end.formatted(.dateTime.hour().minute()))\(s.perHour == nil ? "" : ", after car costs, waiting included")")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        LabeledContent("Offers seen", value: "\(s.offers)")
        if s.orders > 0 {
            LabeledContent("Orders", value: "\(s.orders)")
            LabeledContent("Pay", value: s.pay, format: .currency(code: "USD"))
            LabeledContent("Of it tips", value: s.tips, format: .currency(code: "USD"))
            LabeledContent("Yours after car costs", value: s.keep, format: .currency(code: "USD"))
            LabeledContent("On orders", value: String(format: "%.1f h, %.0f mi", s.engagedMinutes / 60, s.miles))
            LabeledContent("Waiting", value: String(format: "%.1f h", s.waitingMinutes / 60))
        }
    }
}

private struct StoreRow: View {
    var s: StoreMemory
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(s.name).font(.headline).lineLimit(1)
                Spacer()
                Text(String(format: "$%.0f/h", s.perHour)).fontWeight(.semibold)
            }
            Text("\(s.orders) order\(s.orders == 1 ? "" : "s"), \(Int(s.minutes.rounded())) min on average").font(.subheadline).foregroundStyle(.secondary)
            if s.timed >= 2 {
                Label(abs(s.extraMinutes) < 5 ? "About as long as the card says"
                      : String(format: "About %.0f min %@ than the card says", abs(s.extraMinutes), s.extraMinutes > 0 ? "longer" : "less"),
                      systemImage: "clock")
                    .font(.caption).foregroundStyle(s.extraMinutes >= 5 ? Theme.close : Theme.take)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
