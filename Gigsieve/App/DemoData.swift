import Foundation
import OfferKit

/// A believable sample week so the Week screen and the Pro model have something to show before real data exists.
/// Shown only on request, labelled as sample data, never saved and never mixed with the driver's own ledger.
enum DemoData {
    static func ledger(now: Date, calendar: Calendar = .current) -> Ledger {
        var l = Ledger()
        var n = 0
        var rng = SplitMix64(seed: 7)
        func r(_ lo: Double, _ hi: Double) -> Double { lo + Double(rng.next() % 10_000) / 10_000 * (hi - lo) }
        let weekStart = Ledger.weekStart(now, calendar: calendar)
        let stores = ["Sunny Noodle Bar", "Corner Taco Stand", "Maple Bakery", "Golden Wok", "Harbor Grill", "Plum Garden Cafe"]
        // Past three weeks plus this week up to today: dinner shifts 17–21 on five days.
        for dayOffset in stride(from: -21, to: 7, by: 1) {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: weekStart)!
            guard day < now, [2, 3, 4, 6, 7].contains(calendar.component(.weekday, from: day)) else { continue }
            let start = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: day)!
            let end = calendar.date(byAdding: .hour, value: 4, to: start)!
            guard end < now else { continue }
            l.append(.online(platforms: [.uberEats, .doorDash], at: start))
            var t = start.addingTimeInterval(r(300, 900))
            while t < end {
                let minutes = r(14, 34), miles = r(2, 9)
                let platform: Platform = rng.next() % 3 == 0 ? .doorDash : .uberEats
                let base = r(4, 8.5), tip = rng.next() % 6 == 0 ? 0 : r(3, 9)
                let store = stores[Int(rng.next() % UInt64(stores.count))]
                t = t.addingTimeInterval(minutes * 60)
                n += 1
                var d = Delivery(platform: platform, completedAt: t, engagedMinutes: minutes, engagedMiles: miles,
                                             base: base, tip: tip, pickupCity: "Los Angeles", store: store,
                                             shownTip: store == "Harbor Grill" ? tip * 2.5 + 2 : tip)
                d.isShop = n % 5 == 0
                d.shownMinutes = store == "Harbor Grill" ? max(6, minutes - 13) : minutes / (n % 5 == 0 ? 1.35 : 1.05)
                l.append(.delivered(d))
                for k in 0..<3 {
                    l.append(.offerSeen(Offer(platform: platform, pay: base + tip * Double(k) / 2, includesTip: true, minutes: minutes, miles: miles,
                                              seenAt: t.addingTimeInterval(-minutes * 60 - Double(k) * 40))))
                }
                t = t.addingTimeInterval(r(240, 1500))
            }
            l.append(.offline(at: end))
        }
        // Three blocks and one correction, and a week total that one unread order is missing from.
        for (i, b) in [(9.0, 3.0, 81.0), (33.5, 3.5, 98.0), (57.0, 3.0, 74.0)].enumerated() {
            let end = weekStart.addingTimeInterval((b.0 + b.1) * 3600)
            if i == 0 || end < now {
                l.append(.delivered(Delivery(platform: .amazonFlex, completedAt: end, engagedMinutes: b.1 * 60, engagedMiles: 0, base: b.2, tip: 0)))
            }
        }
        l.append(.extraPay(group: "amazonFlex", day: weekStart, amount: 18))
        let week = l.weekTotals(group: "uber", weekOf: now, calendar: calendar)
        l.setPlatformWeek(group: "uber", weekStart: weekStart, amount: week.nonTipPay + week.tips + 23.40, readAt: now)
        let today: [(Double, Double, Double)] = [(11.75, 22, 6.1), (3.5, 21, 7.8), (14.2, 26, 5.4), (6.1, 34, 8.0), (9.4, 19, 3.2), (4.25, 27, 5.5)]
        for (i, o) in today.enumerated() {
            l.append(.offerSeen(Offer(platform: .uberEats, pay: o.0, includesTip: true, minutes: o.1, miles: o.2,
                                      seenAt: max(calendar.startOfDay(for: now), now.addingTimeInterval(Double(-i) * 60)))))
        }
        return l
    }

    /// Per-hour samples for the regime forecast, from the ledger's own deliveries (hour buckets).
    static func hourSamples(_ l: Ledger, calendar: Calendar = .current) -> [RegimeForecast.HourSample] {
        var buckets: [Date: [Delivery]] = [:]
        for d in l.deliveries where d.tipUnknown != true && d.platform != .amazonFlex {
            let h = calendar.dateInterval(of: .hour, for: d.completedAt)!.start
            buckets[h, default: []].append(d)
        }
        return buckets.values.map { ds in
            let eh = ds.reduce(0) { $0 + $1.engagedMinutes } / 60
            let mi = ds.reduce(0) { $0 + $1.engagedMiles }
            let pay = ds.reduce(0) { $0 + $1.base + $1.promo }
            return .init(engagedShare: min(1, eh), milesPerEngagedHour: mi / max(eh, 0.1),
                         nonTipPerEngagedHour: pay / max(eh, 0.1))
        }
    }
}
