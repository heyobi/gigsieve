import XCTest
@testable import OfferKit

final class ValueModelTests: XCTestCase {
    let model = ValueModel(table: .ca2026)
    let profile = DriverProfile()

    func offer(_ id: String) -> Offer {
        let c = SampleCard.all.first { $0.id == id }!
        return OfferParser().parse(lines: c.lines.map(\.text), platform: c.platform, now: SampleCard.referenceNow)!.offer
    }

    func testFreeRules() {
        XCTAssertEqual(model.rulesVerdict(offer("good"), profile: profile).kind, .take)
        let low = model.rulesVerdict(offer("low"), profile: profile)
        XCTAssertEqual(low.kind, .skip)
        XCTAssertTrue(low.reasons.first!.contains("a mile"), low.reasons.joined(separator: "; "))
        XCTAssertTrue(low.spoken.hasPrefix("Skip"))
    }

    /// Below the Prop 22 floor, base pay barely matters: a low-paying but long offer becomes worth it.
    func testRegimeAFlipsALowBaseOffer() {
        let o = Offer(platform: .uberEats, pay: 4, includesTip: true, minutes: 30, miles: 5)
        let b = model.verdict(o, profile: profile, context: MarketContext(opportunityPerHour: 14, regimeAProbability: 0))
        let a = model.verdict(o, profile: profile, context: MarketContext(opportunityPerHour: 14, regimeAProbability: 0.9))
        XCTAssertEqual(b.kind, .skip)
        XCTAssertEqual(a.kind, .take)
        XCTAssertTrue(a.reasons.contains { $0.contains("Prop 22") })
    }

    /// Dead hours lower the bar, rush hours raise it.
    func testOpportunityCostMovesTheBar() {
        let o = Offer(platform: .uberEats, pay: 5, includesTip: false, minutes: 15, miles: 3)
        XCTAssertEqual(model.verdict(o, profile: profile, context: MarketContext(opportunityPerHour: 8)).kind, .take)
        XCTAssertEqual(model.verdict(o, profile: profile, context: MarketContext(opportunityPerHour: 25)).kind, .skip)
    }

    func testDishonestTipsLowerTheValue() {
        let o = Offer(platform: .uberEats, pay: 16, includesTip: true, minutes: 20, miles: 4)
        let honest = model.verdict(o, profile: profile, context: MarketContext(opportunityPerHour: 18, tipRatio: 1))
        let baited = model.verdict(o, profile: profile, context: MarketContext(opportunityPerHour: 18, tipRatio: 0.3))
        XCTAssertLessThan(baited.value, honest.value - 1)
    }

    func testProp22Floor() {
        let t = Prop22Table.ca2026
        XCTAssertEqual(t.hourlyFloor(city: "Los Angeles"), 22.104, accuracy: 0.001)
        XCTAssertEqual(t.hourlyFloor(city: "Fresno"), 20.28, accuracy: 0.001)
        XCTAssertEqual(t.floor(engagedHours: 0.5, engagedMiles: 5, city: "Los Angeles"), 12.902, accuracy: 0.001)
    }

    func testWeekModeOverridesTheForecast() {
        var p = DriverProfile()
        XCTAssertEqual(ValueModel.regimeAProbability(p, forecast: nil), 0, "no history: Prop 22 must not steer verdicts")
        XCTAssertEqual(ValueModel.regimeAProbability(p, forecast: 0.7), 0.7)
        p.weekMode = .below
        XCTAssertEqual(ValueModel.regimeAProbability(p, forecast: 0.1), 1)
        p.weekMode = .above
        XCTAssertEqual(ValueModel.regimeAProbability(p, forecast: 0.9), 0)
        p.weekMode = .below; p.prop22 = false
        XCTAssertEqual(ValueModel.regimeAProbability(p, forecast: 0.9), 0)
    }

    func testVerdictCarriesTheProp22Floor() throws {
        let o = Offer(platform: .uberEats, pay: 23, includesTip: true, minutes: 110, miles: 20)
        let v = model.verdict(o, profile: profile, context: MarketContext(opportunityPerHour: 14, regimeAProbability: 1))
        XCTAssertEqual(try XCTUnwrap(v.prop22Floor), 110.0 / 60 * 22.104 + 20 * 0.37, accuracy: 0.001)
        XCTAssertNil(model.rulesVerdict(o, profile: profile).prop22Floor)
    }

    func testGoalJudgesTimeAndMilesTogether() {
        var p = DriverProfile()
        XCTAssertEqual(model.decide(offer("good"), profile: p, context: nil).kind, .take)
        XCTAssertEqual(model.decide(offer("low"), profile: p, context: nil).kind, .skip)
        // Long but quick and well paid: miles alone must not turn it down.
        let far = Offer(platform: .uberEats, pay: 30, minutes: 40, miles: 18)
        XCTAssertEqual(model.decide(far, profile: p, context: nil).kind, .take)
        // Hardly any miles, but an hour and a half of work.
        let slow = Offer(platform: .uberEats, pay: 20, minutes: 90, miles: 2)
        XCTAssertEqual(model.decide(slow, profile: p, context: nil).kind, .skip)
        let middling = Offer(platform: .uberEats, pay: 13, minutes: 36, miles: 4)
        p.goal = .easy; XCTAssertEqual(model.decide(middling, profile: p, context: nil).kind, .take)
        p.goal = .high; XCTAssertEqual(model.decide(middling, profile: p, context: nil).kind, .skip)
        p.goal = .custom
        XCTAssertEqual(model.decide(far, profile: p, context: MarketContext(opportunityPerHour: 5)).kind, .skip, "own limits hold in Pro")
    }

    /// An hour on the card, 85 minutes in real life.
    func testRealPaceLowersTheRateButRaisesTheGuarantee() throws {
        let shop = Offer(platform: .uberEats, pay: 24, includesTip: true, minutes: 60, miles: 5)
        let p = DriverProfile()
        XCTAssertLessThan(model.goalVerdict(shop, profile: p, pace: 85.0 / 60).netPerHour, model.goalVerdict(shop, profile: p).netPerHour)
        func v(_ pace: Double, _ pA: Double) -> Verdict {
            var c = MarketContext(opportunityPerHour: 14, regimeAProbability: pA); c.pace = pace
            return model.verdict(shop, profile: p, context: c)
        }
        XCTAssertLessThan(v(85.0 / 60, 0).value, v(1, 0).value, "above the guarantee, extra time is lost")
        XCTAssertGreaterThan(v(85.0 / 60, 1).value, v(1, 1).value, "below it, the time really worked counts")
        XCTAssertGreaterThan(try XCTUnwrap(v(85.0 / 60, 1).prop22Floor), try XCTUnwrap(v(1, 1).prop22Floor))
    }

    func testAcceptanceBudget() {
        XCTAssertEqual(AcceptanceBudget(currentRate: 0.9, tierCutoff: nil).declineCost, 0)
        let far = AcceptanceBudget(currentRate: 0.95, tierCutoff: 0.7).declineCost
        let near = AcceptanceBudget(currentRate: 0.71, tierCutoff: 0.7).declineCost
        XCTAssertLessThan(far, 0.01)
        XCTAssertGreaterThan(near, 2)
    }
}

final class LedgerTests: XCTestCase {
    let cal = Calendar(identifier: .gregorian)

    func date(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = d; c.hour = h; c.minute = m
        return cal.date(from: c)!
    }

    func testDedupeAndWeekTotals() {
        var l = Ledger()
        let d = Delivery(platform: .uberEats, completedAt: date(21, 19), engagedMinutes: 30, engagedMiles: 5,
                         base: 4, tip: 3, pickupCity: "Los Angeles")
        XCTAssertTrue(l.append(.delivered(d)))
        XCTAssertFalse(l.append(.delivered(d)), "importing the same row twice must not count twice")
        let t = l.weekTotals(group: "uber", weekOf: date(23, 12), calendar: cal)
        XCTAssertEqual(t.deliveries, 1)
        XCTAssertEqual(t.nonTipPay, 4, accuracy: 0.001)
        XCTAssertEqual(t.floor, 12.902, accuracy: 0.001)
        XCTAssertEqual(t.gapToFloor, 8.902, accuracy: 0.001)
        XCTAssertEqual(l.weekTotals(group: "doorDash", weekOf: date(23, 12), calendar: cal).deliveries, 0)
    }

    func testMissingDays() {
        var l = Ledger()
        l.append(.online(platforms: [.uberEats], at: date(21, 17)))
        l.append(.offline(at: date(21, 21)))
        let missing = l.missingDays(weekOf: date(24, 12), workedWeekdays: Set(1...7), calendar: cal)
        XCTAssertEqual(missing.count, 2)   // Tue 22 and Wed 23
    }

    func testTipRatio() {
        var l = Ledger()
        for i in 0..<6 {
            l.append(.delivered(Delivery(platform: .uberEats, completedAt: date(21, 12, i * 5), engagedMinutes: 20,
                                         engagedMiles: 3, base: 3, tip: 1, store: "Bait Burger", shownTip: 4)))
        }
        XCTAssertEqual(l.tipRatio(platform: .uberEats, store: "Bait Burger"), 0.25, accuracy: 0.001)
        XCTAssertEqual(l.tipRatio(platform: .doorDash), 1)
    }

    func testOpportunityKeepsEmptyHours() throws {
        var l = Ledger()
        l.append(.online(platforms: [.uberEats], at: date(22, 18)))
        l.append(.delivered(Delivery(platform: .uberEats, completedAt: date(22, 18, 30), engagedMinutes: 20,
                                     engagedMiles: 3, base: 6, tip: 4)))
        l.append(.delivered(Delivery(platform: .uberEats, completedAt: date(22, 20), engagedMinutes: 10, engagedMiles: 1, base: 3, tip: 0)))
        l.append(.offline(at: date(22, 21)))
        let m = OpportunityModel.build(from: l, costPerMile: 0.25, calendar: cal)
        let wd = cal.component(.weekday, from: date(22, 18))
        XCTAssertEqual(try XCTUnwrap(m.samples[wd][18].first), 9.25 * 60 / 50, accuracy: 0.001, "known from the start of the first order read")
        XCTAssertEqual(m.samples[wd][19], [0])
        XCTAssertEqual(m.samples[wd][20], [], "nothing read after the last order: not known to be empty")
        XCTAssertTrue(m.bestHours().isEmpty, "one evening is not a habit")
        XCTAssertEqual(m.emptyShare(weekday: wd, hour: 19), 1)
        XCTAssertEqual(m.perHour(weekday: wd, hour: 3), OpportunityModel.prior(hour: 3))
    }
}

final class RegimeTests: XCTestCase {
    func testForecast() {
        let f = RegimeForecast()
        var deep = WeekTotals(); deep.floor = 300; deep.nonTipPay = 150
        XCTAssertEqual(f.forecast(week: deep, remainingHours: 0, history: []).probabilityRegimeA, 1)

        var above = WeekTotals(); above.floor = 100; above.nonTipPay = 300
        let rich = [RegimeForecast.HourSample(engagedShare: 0.8, milesPerEngagedHour: 12, nonTipPerEngagedHour: 35)]
        XCTAssertEqual(f.forecast(week: above, remainingHours: 10, history: rich).probabilityRegimeA, 0)

        let poor = [RegimeForecast.HourSample(engagedShare: 0.6, milesPerEngagedHour: 14, nonTipPerEngagedHour: 12)]
        let r = f.forecast(week: WeekTotals(), remainingHours: 20, history: poor)
        XCTAssertEqual(r.probabilityRegimeA, 1)
        XCTAssertGreaterThan(r.expectedGapAtWeekEnd, 0)

        let a = f.forecast(week: WeekTotals(), remainingHours: 12, history: [])
        let b = f.forecast(week: WeekTotals(), remainingHours: 12, history: [])
        XCTAssertEqual(a, b, "forecasts are deterministic")
    }
}

final class CloudGateTests: XCTestCase {
    let gate = CloudGate()
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testFreeAndProNeverCallTheServer() {
        for kind in CloudGate.CallKind.allCases {
            XCTAssertEqual(gate.authorize(kind, tier: .free, spentToday: 0, now: now), .deniedNotSubscribed)
            XCTAssertEqual(gate.authorize(kind, tier: .pro, spentToday: 0, now: now), .deniedNotSubscribed)
        }
    }

    func testExpiredSubscriptionStopsImmediately() {
        let tier = CloudGate.Tier.coach(expires: now.addingTimeInterval(-1))
        for kind in CloudGate.CallKind.allCases {
            XCTAssertEqual(gate.authorize(kind, tier: tier, spentToday: 0, now: now), .deniedExpired)
        }
    }

    func testDailyCapAndWorstCaseStaysBelowNetPrice() {
        let tier = CloudGate.Tier.coach(expires: now.addingTimeInterval(86400 * 30))
        let net = gate.monthlyPrice * (1 - gate.appleShare)
        XCTAssertLessThan(gate.worstCaseMonthlyCost, net)

        // A normal shift fits: 1 summary + 30 coaching tips + 15 odd-screen reads + 50 syncs.
        var spend = DailySpend()
        let plan: [(CloudGate.CallKind, Int)] = [(.shiftSummary, 1), (.coachingTip, 30), (.oddScreenRead, 15), (.backupSync, 50)]
        for (kind, n) in plan {
            for _ in 0..<n {
                XCTAssertEqual(gate.authorize(kind, tier: tier, spentToday: spend.spent(on: now), now: now), .allowed, "\(kind)")
                spend.record(kind, now: now)
            }
        }
        // A runaway loop is cut off the same day.
        var calls = 0
        while gate.authorize(.coachingTip, tier: tier, spentToday: spend.spent(on: now), now: now) == .allowed, calls < 10_000 {
            spend.record(.coachingTip, now: now); calls += 1
        }
        XCTAssertLessThan(calls, 10_000)
        XCTAssertEqual(gate.authorize(.coachingTip, tier: tier, spentToday: spend.spent(on: now), now: now), .deniedDailyCap)
        XCTAssertEqual(spend.spent(on: now.addingTimeInterval(86400)), 0, "the cap resets the next day")
    }
}
