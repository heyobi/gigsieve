import Foundation
import OfferKit
import UIKit

/// Listens for the watcher extension's Darwin notification and reads the latest offer text from the App Group.
final class WatcherBridge {
    private let onOffer: (Shared.OfferText) -> Void
    private let onTrips: () -> Void
    private var lastSeen: Date = .distantPast

    init(onOffer: @escaping (Shared.OfferText) -> Void, onTrips: @escaping () -> Void) {
        self.onOffer = onOffer
        self.onTrips = onTrips
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(center, observer, { _, observer, _, _, _ in
            guard let observer else { return }
            Unmanaged<WatcherBridge>.fromOpaque(observer).takeUnretainedValue().read()
        }, Shared.offerNotification as CFString, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           Unmanaged.passUnretained(self).toOpaque(), nil, nil)
    }

    private func read() {
        onTrips()
        guard let data = try? Data(contentsOf: Shared.offerURL),
              let text = try? JSONDecoder().decode(Shared.OfferText.self, from: data),
              text.at > lastSeen else { return }
        lastSeen = text.at
        onOffer(text)
    }
}

enum Haptics {
    static func verdict(_ k: Verdict.Kind) {
        let g = UINotificationFeedbackGenerator()
        switch k {
        case .take: g.notificationOccurred(.success)
        case .skip: g.notificationOccurred(.error)
        case .close: g.notificationOccurred(.warning)
        }
    }
}
