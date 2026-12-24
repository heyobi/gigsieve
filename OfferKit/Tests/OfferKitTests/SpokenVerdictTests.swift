import XCTest
@testable import OfferKit

final class SpokenVerdictTests: XCTestCase {
    func testEveryLanguageSaysTheNumbersAndThreeDifferentAnswers() {
        for l in VoiceLanguage.allCases {
            let s = [Verdict.Kind.take, .skip, .close].map { l.sentence($0, perHour: 27, minutes: 35) }
            XCTAssertEqual(Set(s).count, 3, l.rawValue)
            for t in s { XCTAssertTrue(t.contains("27") && t.contains("35"), t) }
            XCTAssertFalse(l.sentence(.take, perHour: 27, minutes: nil).contains("35"))
        }
        XCTAssertEqual(VoiceLanguage.tr.sentence(.take, perHour: 27, minutes: 35), "Bunu al. Saatte 27 dolar, 35 dakika.")
        XCTAssertTrue(VoiceLanguage.ru.sentence(.skip, perHour: 21, minutes: 33).contains("21 доллар в час, 33 минуты"))
    }

    func testPhoneLanguageIsTheDefault() {
        XCTAssertEqual(VoiceLanguage.best(for: ["tr-US", "en-US"]), .tr)
        XCTAssertEqual(VoiceLanguage.best(for: ["xx", "es-419"]), .es)
        XCTAssertEqual(VoiceLanguage.best(for: ["xx"]), .en)
    }

    func testCarCostFromMpg() {
        var p = DriverProfile()
        XCTAssertEqual(p.vehicle.costPerMile, p.costPerMile, accuracy: 0.001, "30 mpg is the default car")
        p.vehicle.mpg = 45
        XCTAssertEqual(p.costPerMile, 4.5 / 45 + 0.10, accuracy: 0.001)
        let good = Offer(platform: .uberEats, pay: 12, minutes: 25, miles: 10)
        var thirsty = p; thirsty.vehicle.mpg = 15
        XCTAssertGreaterThan(ValueModel().goalVerdict(good, profile: p).netPerHour, ValueModel().goalVerdict(good, profile: thirsty).netPerHour)
    }
}
