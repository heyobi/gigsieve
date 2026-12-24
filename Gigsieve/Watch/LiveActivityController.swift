import ActivityKit
import Foundation
import OfferKit

/// Shows the latest verdict in the Dynamic Island and on the Lock Screen while the in-app watcher runs.
@MainActor
final class LiveActivityController {
    private var activity: Activity<VerdictActivity>?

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
        // An offer is only on screen for about a minute.
        Task { await activity.update(.init(state: state, staleDate: Date().addingTimeInterval(60))) }
    }

    func end() {
        let a = activity
        activity = nil
        Task { await a?.end(nil, dismissalPolicy: .immediate) }
    }
}
