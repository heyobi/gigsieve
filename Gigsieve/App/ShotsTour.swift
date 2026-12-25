import Foundation
import OfferKit

/// Screenshot tour for CI (launch argument `-shots`). Sets up each screen, writes its name to Documents/shots/ready,
/// then waits for scripts/sim-shots.sh to write the same name to Documents/shots/next.
@MainActor
enum ShotsTour {
    static func runIfRequested(_ model: AppModel) {
        guard ProcessInfo.processInfo.arguments.contains("-shots") else { return }
        Task { @MainActor in
            model.consented = false
            await step("0-consent")
            model.profile.move(to: "CA")
            model.profile.city = "Los Angeles"
            model.consented = true
            model.speak = false
            model.showSample()
            model.plan = .free
            model.tab = .live
            model.playDemo(SampleCard.all[0])
            try? await Task.sleep(for: .seconds(4))
            await step("1-take")
            model.playDemo(SampleCard.all[1])
            try? await Task.sleep(for: .seconds(4))
            await step("2-skip")
            model.plan = .pro
            model.playDemo(SampleCard.all[4])
            try? await Task.sleep(for: .seconds(4))
            await step("3-pro")
            model.handle(lines: ["Delivery", "$10.00", "20 min • 4.0 mi", "Includes expected tip", "Maple Bakery", "Accept"], platform: .uberEats)
            let base = model.last?.offer
            model.handle(lines: ["Add a delivery", "+ $13.00", "+ 7 min • + 0.8 mi", "Includes expected tip", "Golden Wok", "Accept"], platform: .uberEats, onto: base)
            await step("3b-extra")
            model.showNumbers = true
            try? await Task.sleep(for: .seconds(2))
            await step("3c-numbers")
            model.showNumbers = false
            model.tab = .week
            try? await Task.sleep(for: .seconds(2))
            await step("4-week")
            model.showOrders = true
            try? await Task.sleep(for: .seconds(2))
            await step("4b-orders")
            model.showOrders = false
            model.tab = .settings
            try? await Task.sleep(for: .seconds(2))
            await step("5-rules")
            model.shotSheet = .advanced
            try? await Task.sleep(for: .seconds(2))
            await step("6-advanced")
            model.shotSheet = nil
            model.profile.move(to: "WA")
            model.profile.city = Region.seattle
            try? await Task.sleep(for: .seconds(2))
            await step("6b-seattle")
            try? await Task.sleep(for: .seconds(1))
            model.shotSheet = .diagnostics
            try? await Task.sleep(for: .seconds(2))
            await step("7-diagnostics")
            model.shotSheet = nil
            model.profile.move(to: "CA")
            model.paywallShot = true
            try? await Task.sleep(for: .seconds(1))
            model.showPro = true
            try? await Task.sleep(for: .seconds(2))
            await step("8-pro")
            await step("done")
        }
    }

    private static var dir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shots")
    }

    private static func step(_ name: String) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Task.checkCancellation()
        try? await Task.sleep(for: .seconds(1.5))
        try? name.write(to: dir.appendingPathComponent("ready"), atomically: true, encoding: .utf8)
        for _ in 0..<300 {
            if (try? String(contentsOf: dir.appendingPathComponent("next"), encoding: .utf8)) == name { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
