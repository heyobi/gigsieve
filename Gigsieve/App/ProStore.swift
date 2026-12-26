import StoreKit
import SwiftUI

/// Gigsieve Pro: bought once with StoreKit 2. Apple handles the payment; the app only learns whether Pro is owned.
@MainActor
final class ProStore: ObservableObject {
    static let shared = ProStore()
    static let productID = "com.heyobi.gigsieve.pro"

    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    @Published var message: String?
    private var updates: Task<Void, Never>?

    /// The screenshot tour and the simulator tests set the plan themselves.
    private static var scripted: Bool {
        #if targetEnvironment(simulator)
        let a = ProcessInfo.processInfo.arguments
        return a.contains("-shots") || a.contains("-fakewatch")
        #else
        return false
        #endif
    }

    func start() {
        guard updates == nil, !Self.scripted else { return }
        updates = Task { [weak self] in
            for await r in Transaction.updates {
                if case .verified(let t) = r { await t.finish(); await self?.refresh() }
            }
        }
        Task { await load(); await refresh() }
    }

    func load() async {
        guard product == nil else { return }
        product = try? await Product.products(for: [Self.productID]).first
    }

    /// Works offline too: iOS keeps the receipts on the phone. A refund takes Pro away again.
    func refresh() async {
        var owned = false
        for await r in Transaction.currentEntitlements {
            if case .verified(let t) = r, t.productID == Self.productID, t.revocationDate == nil { owned = true }
        }
        let plan: AppModel.Plan = owned ? .pro : .free
        if AppModel.shared.plan != plan { AppModel.shared.plan = plan }
    }

    func buy() async {
        busy = true
        defer { busy = false }
        await load()
        guard let product else { message = "The App Store did not send a price for Pro, so it can't be bought right now. Nothing was charged."; return }
        do {
            switch try await product.purchase() {
            case .success(.verified(let t)): await t.finish(); await refresh()
            case .success: message = "Apple could not confirm the purchase. Try Restore purchase in a moment."
            case .pending: message = "The purchase is waiting for approval."
            default: break
            }
        } catch { message = "The purchase did not go through." }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        try? await AppStore.sync()
        await refresh()
        message = AppModel.shared.plan == .pro ? "Gigsieve Pro is unlocked." : "No earlier purchase was found for this Apple Account."
    }
}

/// What Pro adds, what stays free, one price.
struct ProView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = ProStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Gigsieve Pro").font(.system(.largeTitle, design: .rounded, weight: .heavy)).foregroundStyle(Theme.accent)
                        Text("Pay once. No subscription.").font(.title3.weight(.semibold))
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        point("clock.badge.exclamationmark", "Store memory", "Which stores keep you waiting, from your own last orders there.")
                        point("chart.bar", "What a shift really paid", "Dollars an hour with the waiting and car costs counted, and your best hours.")
                        point("plus.square.on.square", "Extra orders, side by side", "The extra alone, your order, and both together.")
                        point("brain.head.profile", "Answers that learn from you", "Your real pace, and what this hour usually brings you.")
                        if model.profile.prop22 { point("shield.lefthalf.filled", "Your Prop 22 week", "Counted in the answer, as an estimate.") }
                    }
                    Text("Free stays free: the answer to every offer, the voice, the marks on lists of blocks and your week.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if let m = store.message { Text(m).font(.footnote).multilineTextAlignment(.center) }
                    if model.plan == .pro && !model.paywallShot {
                        Label("Pro is unlocked", systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(Theme.take).padding(.vertical, 14)
                    } else {
                        Button { Task { await store.buy() } } label: {
                            Group {
                                if store.busy { ProgressView() } else {
                                    Text(store.product.map { "Unlock Pro for \($0.displayPrice)" } ?? (model.paywallShot ? "Unlock Pro for $14.99" : "Unlock Pro"))
                                }
                            }
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.accent).disabled(store.busy)
                        Button("Restore purchase") { Task { await store.restore() } }.font(.subheadline).disabled(store.busy)
                    }
                    HStack(spacing: 16) {
                        Link("Privacy", destination: URL(string: "https://github.com/heyobi/gigsieve/blob/main/PRIVACY.md")!)
                        Link("Terms", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    }
                    .font(.caption).tint(.secondary)
                }
                .padding(.horizontal, 24).padding(.vertical, 12)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .task { store.message = nil; await store.load() }
        }
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(Theme.accent).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
