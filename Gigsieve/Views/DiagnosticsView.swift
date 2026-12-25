import SwiftUI

/// Numbers for real-shift testing. Everything here stays on the phone unless the driver shares it.
struct DiagnosticsView: View {
    @State private var stats: Shared.WatcherStats?
    @State private var recent: [Shared.OfferText] = []
    @State private var stops: [Shared.Stop] = []

    var body: some View {
        Form {
            if let s = stats {
                Section("Last watching session") {
                    row("Watcher", s.source == .inApp ? "In app" : "Broadcast extension")
                    row("Started", s.startedAt.formatted(date: .abbreviated, time: .shortened))
                    row("Last update", s.updatedAt.formatted(date: .omitted, time: .standard))
                    row("Ended", s.stoppedAt == nil ? "Still watching" : s.stopReason ?? "By you")
                    if let n = s.resumed, n > 0 { row("Stopped and went on by itself", "\(n)×") }
                    row("Length", String(format: "%.1f h", s.hours))
                }
                Section("Reading") {
                    row("Offers seen", "\(s.offers)")
                    row("Offers per hour", s.hours > 1.0 / 6 ? String(format: "%.1f", Double(s.offers) / s.hours) : "–")
                    row("Screens checked", "\(s.framesLooked)")
                    row("Text reads", "\(s.ocrRuns)")
                    row("Read time, average", String(format: "%.0f ms", s.ocrMillisAverage))
                    row("Read time, longest", String(format: "%.0f ms", s.ocrMillisMax))
                }
                Section("Phone") {
                    row("Memory now", String(format: "%.0f MB", s.memoryMB))
                    row("Memory peak", String(format: "%.0f MB", s.memoryPeakMB))
                    if let h = s.hottest { row("Phone got", ["normal", "warm", "hot", "very hot"][min(max(h, 0), 3)]) }
                    row("Battery per hour, whole phone", s.batteryPerHour.map { $0 <= 0 ? "Charging" : String(format: "%.0f%%", $0) } ?? "after 10 minutes")
                    row("Time spent reading", String(format: "%.1f%%", s.readingShare * 100))
                }
            } else {
                Section { Text("No watching session yet.").foregroundStyle(.secondary) }
            }
            if !stops.isEmpty {
                Section("When watching stopped by itself") {
                    ForEach(Array(stops.reversed().enumerated()), id: \.offset) { _, s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.at.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
                            Text(s.reason).font(.subheadline)
                        }
                    }
                }
            }
            Section {
                if recent.isEmpty { Text("No offers read yet.").foregroundStyle(.secondary) }
                ForEach(Array(recent.reversed().enumerated()), id: \.offset) { _, r in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.at.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        Text(r.lines.joined(separator: "\n")).font(.caption.monospaced())
                        ShareLink("Share this text", item: r.lines.joined(separator: "\n")).font(.caption)
                    }
                }
            } header: { Text("Offer text we read") } footer: {
                Text("Text of the last 50 offers, kept only on this phone. It can include store names and drop-off areas, so check it before sharing.")
            }
            if stats != nil || !recent.isEmpty {
                Button("Clear diagnostics", role: .destructive) {
                    Shared.clearDiagnostics()
                    reload()
                }
            }
        }
        .navigationTitle("Diagnostics")
        .task {
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func reload() {
        stats = Shared.loadStats()
        recent = Shared.loadRecent()
        stops = Shared.loadStops()
    }

    private func row(_ title: String, _ value: String) -> some View { LabeledContent(title, value: value) }
}
