import ActivityKit
import Foundation
import OfferKit
import os
import UIKit

/// Shows the latest verdict in the Dynamic Island and on the Lock Screen while the in-app watcher runs.
/// Every update expires after `maxAge` and a heartbeat renews it, so if the app is gone the eye shows closed.
@MainActor
final class LiveActivityController {
    private var activity: Activity<VerdictActivity>?
    private var state = VerdictActivity.ContentState.waiting
    private var reset: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private(set) var paused = false
    private var platform = ""
    private var marks: [VerdictActivity.ContentState.Kind] = []
    /// Updates go out one after another: sent side by side, an older one could land on top of a verdict.
    private var sending: Task<Void, Never>?
    private var verdictAt = Date.distantPast
    private var watch: Task<Void, Never>?
    private var idle: Task<Void, Never>?
    /// The driver swiped the panel away, or left the eye closed for long. No panel means not watching.
    var onGone: () -> Void = {}
    private static let maxAge: TimeInterval = 90
    /// Long enough for a break: opening the eye again needs no permission, starting again does.
    private static let closedEyeLimit: TimeInterval = 2 * 3600

    /// Removes activities a previous run of the app left behind.
    /// Only those: a panel opened while this runs is ours, and removing it would stop the watching that just began.
    static func endLeftovers() {
        let old = Activity<VerdictActivity>.activities
        Task { for a in old { await a.end(nil, dismissalPolicy: .immediate) } }
    }

    nonisolated static func endAll() async {
        for a in Activity<VerdictActivity>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// The app is being closed: wait for the panel to go, because nothing of ours runs afterwards.
    nonisolated static func endAllNow() {
        let done = DispatchSemaphore(value: 0)
        Task.detached { await endAll(); done.signal() }
        _ = done.wait(timeout: .now() + 2)
    }

    func start(platform: String) {
        paused = false
        idle?.cancel()
        self.platform = platform
        if activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled {
            state = .waiting
            activity = try? Activity.request(attributes: VerdictActivity(platform: platform), content: content(.waiting))
            watch?.cancel()
            if let a = activity {
                watch = Task { [weak self] in
                    for await s in a.activityStateUpdates where s == .dismissed {
                        guard let self, self.activity?.id == a.id else { return }
                        self.activity = nil
                        self.onGone()
                    }
                }
            }
        } else {
            push(.waiting)
        }
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(40))
                guard !Task.isCancelled, let self else { return }
                self.push(self.state)
            }
        }
    }

    func setPaused(_ p: Bool) {
        paused = p
        reset?.cancel()
        push(p ? .paused : .waiting)
        idle?.cancel()
        guard p else { return }
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.closedEyeLimit))
            guard !Task.isCancelled, let self, self.paused else { return }
            self.onGone()
        }
    }

    func setPlatform(_ name: String) {
        platform = name
        marks = []
        reset?.cancel()
        push(paused ? .paused : .waiting)
    }

    func show(offer: Offer, verdict: Verdict, quiet: Bool = false) {
        guard !paused else { return }
        let kind: VerdictActivity.ContentState.Kind
        let title: LocalizedStringResource
        let own = offer.owned == true
        switch verdict.kind {
        case .take: kind = .take; title = own ? "Your block: TAKE" : "New offer: TAKE"
        case .skip: kind = .skip; title = own ? "Your block: SKIP" : "New offer: SKIP"
        case .close: kind = .close; title = own ? "Your block: CLOSE CALL" : "New offer: CLOSE CALL"
        }
        // The guarantee stands under the pay already: the line below it can say something else.
        let reason = verdict.reasons.first { verdict.prop22Floor == nil || !$0.contains("Prop 22") } ?? verdict.reasons.first ?? ""
        verdictAt = Date()
        // The alert opens the Dynamic Island and plays a sound, so two SKIPs in a row still look like two offers.
        push(.init(kind: kind, pay: offer.pay, perHour: verdict.netPerHour, reason: reason,
                   prop22Floor: verdict.prop22Floor, extra: offer.isExtra),
             alert: quiet ? nil : AlertConfiguration(title: title, body: "\(reason)", sound: .default))
        // An offer is only on screen for about a minute: then go back to waiting, so an old verdict never lingers.
        backToWaiting(after: 60)
    }

    /// One mark per block on the list, without a sound: a block worth taking announces itself through `show`.
    func showList(_ kinds: [Verdict.Kind], note text: String) {
        marks = kinds.map { $0 == .take ? .take : $0 == .skip ? .skip : .close }
        guard !paused else { return }
        // The list and its best block come from the same look but by two ways. Whichever is first, the verdict stays.
        if state.kind != .waiting, Date().timeIntervalSince(verdictAt) < 2 { push(state); return }
        guard !marks.isEmpty else {
            // The page is gone, and its answer with it. A block just opened gets its own answer right after this.
            reset?.cancel()
            push(.waiting)
            return
        }
        push(.init(kind: .waiting, pay: nil, perHour: nil, reason: text))
        backToWaiting(after: 60)
    }

    /// A short message (no alert), then back to waiting.
    func note(_ text: String, for seconds: Double = 15) {
        guard !paused else { return }
        push(.init(kind: .waiting, pay: nil, perHour: nil, reason: text))
        backToWaiting(after: seconds)
    }

    /// Watching ended without the driver wanting it. The panel stays and says so, with a sound: silence would look like
    /// a quiet hour.
    func lost() {
        reset?.cancel()
        heartbeat?.cancel()
        idle?.cancel()
        paused = false
        marks = []
        push(.stopped, alert: AlertConfiguration(title: "Gigsieve stopped watching", body: "Tap the eye to start again.", sound: .default))
    }

    func end() {
        reset?.cancel()
        heartbeat?.cancel()
        idle?.cancel()
        paused = false
        guard let a = activity else { return }
        activity = nil
        // Once capture stops iOS may suspend the app at once: ask for the moment it takes to remove the eye.
        let app = UIApplication.shared
        let id = app.beginBackgroundTask(withName: "end-activity")
        Task {
            await a.end(nil, dismissalPolicy: .immediate)
            app.endBackgroundTask(id)
        }
    }

    // MARK: helpers

    private func content(_ s: VerdictActivity.ContentState) -> ActivityContent<VerdictActivity.ContentState> {
        var s = s
        s.platform = platform
        s.marks = marks.isEmpty || s.kind == .paused ? nil : marks
        return .init(state: s, staleDate: Date().addingTimeInterval(Self.maxAge))
    }

    private func push(_ s: VerdictActivity.ContentState, alert: AlertConfiguration? = nil) {
        state = s
        guard let activity else { return }
        let c = content(s)
        let before = sending
        sending = Task {
            await before?.value
            #if targetEnvironment(simulator)
            let what = "\(c.state.kind.rawValue), \(c.state.marks?.count ?? 0) marks, alert \(alert != nil)"
            Logger().notice("gigsieve-step sending \(what, privacy: .public)")
            #endif
            await activity.update(c, alertConfiguration: alert)
            #if targetEnvironment(simulator)
            Logger().notice("gigsieve-step sent \(what, privacy: .public)")
            #endif
        }
    }

    private func backToWaiting(after seconds: Double) {
        reset?.cancel()
        reset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !self.paused else { return }
            self.marks = []
            self.push(.waiting)
        }
    }
}
