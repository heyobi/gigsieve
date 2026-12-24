import ActivityKit
import Foundation
import OfferKit

/// Shows the latest verdict in the Dynamic Island and on the Lock Screen while the in-app watcher runs.
@MainActor
final class LiveActivityController {
    private var activity: Activity<VerdictActivity>?
    private var reset: Task<Void, Never>?

    func start(platform: String) {
        guard activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity.request(attributes: VerdictActivity(platform: platform),
                                         content: .init(state: .waiting, staleDate: nil))
    }

    func show(offer: Offer, verdict: Verdict) {
        guard let activity else { return }
        let kind: VerdictActivity.ContentState.Kind
        switch verdict.kind {
        case .take: kind = .take
        case .skip: kind = .skip
        case .close: kind = .close
        }
        let state = VerdictActivity.ContentState(kind: kind, pay: offer.pay, perHour: verdict.netPerHour,
                                                 reason: verdict.reasons.first ?? "",
                                                 prop22Floor: verdict.prop22Floor)
        let title: LocalizedStringResource
        switch verdict.kind {
        case .take: title = "New offer: TAKE"
        case .skip: title = "New offer: SKIP"
        case .close: title = "New offer: CLOSE CALL"
        }
        // The alert opens the Dynamic Island and plays a sound, so two SKIPs in a row still look like two offers.
        let alert = AlertConfiguration(title: title, body: "\(verdict.reasons.first ?? "")", sound: .default)
        reset?.cancel()
        reset = Task {
            await activity.update(.init(state: state, staleDate: Date().addingTimeInterval(60)), alertConfiguration: alert)
            // An offer is only on screen for about a minute: then go back to waiting, so an old verdict never lingers.
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            await activity.update(.init(state: .waiting, staleDate: nil))
        }
    }

    /// A short message (no alert), then back to waiting.
    func note(_ text: String) {
        guard let activity else { return }
        reset?.cancel()
        reset = Task {
            await activity.update(.init(state: .init(kind: .waiting, pay: nil, perHour: nil, reason: text), staleDate: nil))
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            await activity.update(.init(state: .waiting, staleDate: nil))
        }
    }

    func end() {
        reset?.cancel()
        let a = activity
        activity = nil
        Task { await a?.end(nil, dismissalPolicy: .immediate) }
    }
}
