import CoreVideo
import Foundation
import os
import OfferKit
import UIKit

/// One frame → offer → verdict pipeline, shared by both watchers (compiled into the app and the broadcast extension):
/// - iOS 27 in-app capture (`ScreenWatcher`, no 50 MB limit, accurate text recognition);
/// - iOS 26 and earlier broadcast extension (`SampleHandler`, fast recognition only).
/// It looks at most every `minInterval` seconds, runs OCR only when the screen changed and only on the band that changed,
/// speaks the verdict itself and hands over text lines to the app. No image is ever stored or sent.
final class WatchPipeline {
    let source: Shared.WatcherStats.Source
    private let fast: Bool
    private var gate: ChangeGate
    private let parser = OfferParser()
    private let queue = DispatchQueue(label: "gigsieve.watch.ocr", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    private var paused = false
    private var ownScreen = false
    /// Text reads in a row without an offer: a moving map would otherwise keep the reader busy all shift.
    private var misses = 0
    /// Looks in a row that were asked for because a card seemed half drawn.
    private var again = 0
    /// The newest frame that came too early to be looked at. iOS sends none while the screen stands still, so without
    /// this a page that appears between two looks and then rests would never be read.
    private var pending: (CVPixelBuffer, CGImagePropertyOrientation)?
    private var pendingSet = false
    private var readingBlocks = false
    /// The app the last order card or page belonged to, for cards that do not name theirs.
    private var orderApp: Platform?
    /// The driver is scrolling through earnings: rows must not slip by between two looks.
    private var readingEarnings = false
    private let baseInterval: TimeInterval
    private var repeats = RepeatFilter()
    private var trips = TripReader()
    private var route = RouteTracker()
    private var earnings = EarningsReader()
    private var lastUndatedHint = Date.distantPast
    private var lastHeatHint = Date.distantPast
    private var lastOfferAt = Date.distantPast
    private var unreadable = 0
    private var lastList: (marks: [Verdict.Kind], note: String) = ([], "")
    private enum FlexPage { case other, list, block }
    private var lastPage = FlexPage.other
    /// In the app only: the page in front belongs to another delivery app than the one selected.
    var onPlatform: ((Platform) -> Void)?
    /// In the app only: the answers for a list of blocks and a line about it. Empty when the list is gone.
    var onList: (([Verdict.Kind], String) -> Void)?
    /// In the app only, when the driver switched Apple Maps on: what the map knows about an offer. Waits a moment at most.
    var facts: ((Offer, Shared.OfferText) async -> Offer.Facts?)?
    /// In the app only: a short message for the panel.
    var onHint: ((String) -> Void)?
    private var blocks = BlockWatcher()
    private var stats: Shared.WatcherStats
    private var lastStatsWrite = Date.distantPast
    private let speaker = Speaker()

    init(source: Shared.WatcherStats.Source, fast: Bool, minInterval: TimeInterval = 1) {
        self.source = source
        self.fast = fast
        baseInterval = minInterval
        gate = ChangeGate(minInterval: minInterval, threshold: 0.02)
        UIDevice.current.isBatteryMonitoringEnabled = true
        stats = Shared.WatcherStats(source: source, startedAt: Date(), batteryAtStart: Self.battery())
        writeStats(force: true)
    }

    /// Capture stopped by itself and went on.
    func resumed() {
        lock.lock()
        stats.resumed = (stats.resumed ?? 0) + 1
        gate = ChangeGate(minInterval: baseInterval, threshold: 0.02)
        lock.unlock()
        writeStats(force: true)
    }

    func finish(reason: String? = nil) {
        lock.lock(); stats.stoppedAt = Date(); stats.stopReason = reason; pending = nil; lock.unlock()
        writeStats(force: true)
    }

    /// Closed eye: frames are dropped unread. Opening it again reads the whole screen once.
    func setPaused(_ p: Bool) {
        lock.lock()
        paused = p
        pending = nil
        if !p { gate = ChangeGate(minInterval: baseInterval, threshold: 0.02); misses = 0 }
        lock.unlock()
    }

    /// True while Gigsieve itself is in front: there is nothing to read but our own cards.
    func setOwnScreen(_ own: Bool) {
        lock.lock()
        ownScreen = own
        pending = nil
        if !own { gate = ChangeGate(minInterval: baseInterval, threshold: 0.02); misses = 0 }
        lock.unlock()
    }

    /// Call with the lock held. Heat and power change while nothing is read, so this is set before every look.
    private func setPace() {
        let p = ProcessInfo.processInfo
        let heat: ReadingPace.Heat = switch p.thermalState {
        case .nominal: .cool
        case .fair: .warm
        case .serious: .hot
        case .critical: .tooHot
        @unknown default: .warm
        }
        gate.lookInterval = ReadingPace.look(lowPower: p.isLowPowerModeEnabled, heat: heat)
        gate.minInterval = ReadingPace.interval(base: baseInterval, list: readingBlocks || readingEarnings, misses: misses,
                                    lowPower: p.isLowPowerModeEnabled, heat: heat)
    }

    /// Call with the lock held. Not in the broadcast extension, which has little memory.
    private func keep(_ pixels: CVPixelBuffer, _ orientation: CGImagePropertyOrientation, now: Date) {
        guard !fast else { return }
        pending = (pixels, orientation)
        guard !pendingSet else { return }
        pendingSet = true
        queue.asyncAfter(deadline: .now() + max(0.1, gate.nextLook.timeIntervalSince(now) + 0.02)) { [weak self] in self?.lookAtPending() }
    }

    private func lookAtPending() {
        lock.lock()
        pendingSet = false
        let p = pending
        pending = nil
        lock.unlock()
        if let p { process(p.0, orientation: p.1) }
    }

    /// Call from the capture callback. Cheap when nothing changed: one 64×128 luma thumbnail.
    func process(_ pixels: CVPixelBuffer, orientation: CGImagePropertyOrientation, now: Date = Date()) {
        lock.lock()
        guard !paused, !ownScreen else { lock.unlock(); return }
        guard !busy, gate.wantsFrame(at: now) else {
            keep(pixels, orientation, now: now)
            lock.unlock()
            return
        }
        pending = nil
        let hot = ProcessInfo.processInfo.thermalState == .critical && now.timeIntervalSince(lastHeatHint) > 300
        if hot { lastHeatHint = now }
        defer { if hot { onHint?("Your phone is very hot. Reading slowly until it cools down.") } }
        stats.framesLooked += 1
        setPace()
        guard let sig = Self.signature(pixels), let band = gate.check(sig, at: now) else {
            if gate.withheld { keep(pixels, orientation, now: now) }
            lock.unlock(); writeStats(); return
        }
        busy = true
        lock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            autoreleasepool {
                let t0 = Date()
                var lines = (try? TextReader.lines(in: pixels, orientation: orientation, fast: self.fast, band: band)) ?? []
                #if targetEnvironment(simulator)
                // Only drawn sample pages reach this in the simulator (PanelTests).
                let took = Date().timeIntervalSince(t0), part = "\(band)", app = Self.snapshot()?.platform ?? "no snapshot", text = lines.joined(separator: " | ")
                Logger().notice("gigsieve-step read \(part, privacy: .public) in \(took, privacy: .public) s, app \(app, privacy: .public): \(text, privacy: .public)")
                #endif
                // The broadcast extension cannot know which app is in front, but it can recognise our pages.
                if OfferParser.isOwnScreen(lines.map { $0.lowercased() }) {
                    self.lock.lock(); self.busy = false; self.lock.unlock()
                    return
                }
                if self.handleEarnings(&lines, pixels, orientation, band: band, now: now, started: t0) { return }
                var area = band
                func whole() -> Bool { self.parser.parse(lines: lines, platform: .other, now: now).map { $0.hasButton && $0.confidence >= 0.6 } ?? false }
                var hint = OfferParser.hintsAtCard(lines)
                // The card may be larger than the part that moved.
                if hint, area.upperBound - area.lowerBound < 0.9, !whole() {
                    lines = (try? TextReader.lines(in: pixels, orientation: orientation, fast: self.fast)) ?? lines
                    area = 0...1
                    hint = OfferParser.hintsAtCard(lines)
                }
                // Still not whole: the card alone, without the map, is often read better.
                if hint, !self.fast, !whole(), let card = try? TextReader.lines(in: pixels, orientation: orientation, fast: false, band: 0.42...1),
                   self.parser.parse(lines: card, platform: .other, now: now).map({ $0.hasButton && $0.confidence >= 0.6 }) ?? false {
                    lines = card
                }
                // Still being drawn, perhaps: look once or twice more, however little changes until then.
                let halfDrawn = hint && !whole()
                self.lock.lock()
                if !halfDrawn { self.again = 0 } else if self.again < 2 { self.again += 1; self.gate.lookAgain() }
                if !hint, area.lowerBound < 0.6, area.upperBound > 0.85 { self.repeats.gone(at: now) }
                self.lock.unlock()
                let sensed = self.sense(lines)
                if self.handleBlocks(&lines, pixels, orientation, sensed: sensed, band: area, now: now, started: t0) { return }
                // A history page: read all of it, not only the part that moved.
                if OfferParser.isPastTrip(lines.map { $0.lowercased() }) {
                    lines = (try? TextReader.lines(in: pixels, orientation: orientation, fast: self.fast)) ?? lines
                }
                let ms = Date().timeIntervalSince(t0) * 1000
                var announce: Offer?
                var trip: PastTrip?
                var onto: Offer?
                self.lock.lock()
                self.stats.ocrRuns += 1
                self.stats.ocrMillisTotal += ms
                self.stats.ocrMillisMax = max(self.stats.ocrMillisMax, ms)
                let parsed = self.parser.parse(lines: lines, platform: .other, now: now)
                self.misses = parsed?.hasButton == true ? 0 : self.misses + 1
                if let parsed, parsed.hasButton, parsed.confidence >= 0.6,
                   self.repeats.isNew(parsed.offer, at: now) {
                    self.stats.offers += 1
                    announce = parsed.offer
                    onto = self.route.offer(parsed.offer, at: now)
                }
                self.route.page(lines.map { $0.lowercased() }, isCard: parsed?.hasButton == true || OfferParser.isUnreadOffer(lines), at: now)
                if parsed?.hasButton == true, parsed?.confidence ?? 0 >= 0.6 { self.lastOfferAt = now; self.unreadable = 0 }
                // An offer that cannot be read must not pass in silence: say so, once it is clear it is no half-drawn card.
                self.unreadable = now.timeIntervalSince(self.lastOfferAt) > 30 && OfferParser.isUnreadOffer(lines) ? self.unreadable + 1 : 0
                let tell = self.unreadable == 2
                trip = self.trips.feed(lines, at: now)
                self.busy = false
                self.lock.unlock()
                if let trip { Shared.handOver([.trip(trip)]) }
                if tell { self.onHint?("An offer is open, but I can't read it. This one is yours to judge.") }
                if let offer = announce {
                    let text = Shared.OfferText(lines: lines, at: now, onto: onto)
                    Shared.handOver(text)
                    Shared.appendRecent(text)
                    self.speak(offer, text, on: sensed, now: now)
                }
                self.writeStats(force: announce != nil)
            }
        }
    }

    /// The driver's own earnings pages, in whichever app they opened them. They are recorded and never judged as offers.
    private func handleEarnings(_ lines: inout [String], _ pixels: CVPixelBuffer, _ orientation: CGImagePropertyOrientation,
                                band: ClosedRange<Double>, now: Date, started: Date) -> Bool {
        let page = EarningsReader.isEarningsPage(lines.map { $0.lowercased() })
        lock.lock(); readingEarnings = page; lock.unlock()
        guard page else { return false }
        if band.upperBound - band.lowerBound < 0.99 {
            lines = (try? TextReader.lines(in: pixels, orientation: orientation, fast: fast)) ?? lines
        }
        let ms = Date().timeIntervalSince(started) * 1000
        lock.lock()
        stats.ocrRuns += 1
        stats.ocrMillisTotal += ms
        stats.ocrMillisMax = max(stats.ocrMillisMax, ms)
        let r = earnings.feed(lines, at: now)
        let hint = r.undated > 0 && r.items.isEmpty && now.timeIntervalSince(lastUndatedHint) > 20
        if hint { lastUndatedHint = now }
        misses = 0
        busy = false
        lock.unlock()
        if !r.items.isEmpty { Shared.handOver(r.items) }
        if hint { onHint?("Not read yet: scroll up to the date, then down slowly.") }
        writeStats()
        return true
    }

    /// The page itself says which app it is, so the driver need not choose. Rides and food of one company count as one.
    private func sense(_ lines: [String]) -> Platform? {
        guard let snap = Self.snapshot(), let now = Platform(rawValue: snap.platform) else { return nil }
        var found = AppSense.platform(lines.map { $0.lowercased() })
        // An order card can never be a Flex block, even when it does not say whose it is.
        if found == nil, now == .amazonFlex, AppSense.isOrderCard(lines) {
            found = orderApp ?? [Platform.uberEats, .doorDash, .instacart, .grubhub].first { snap.apps?.contains($0.prop22Group) ?? true } ?? .uberEats
        }
        guard let p = found, snap.apps?.contains(p.prop22Group) ?? true else { return nil }
        if p != .amazonFlex { orderApp = p }
        if p.prop22Group != now.prop22Group { onPlatform?(p); return p }
        return now
    }

    /// Amazon Flex shows a list of blocks that changes with every refresh, not one offer card.
    /// Returns true when the page was one of its pages. Any other page goes the usual way, whichever app is selected.
    private func handleBlocks(_ lines: inout [String], _ pixels: CVPixelBuffer, _ orientation: CGImagePropertyOrientation,
                              sensed: Platform?, band: ClosedRange<Double>, now: Date, started: Date) -> Bool {
        let snap = Self.snapshot()
        let flex = (sensed?.rawValue ?? snap?.platform) == Platform.amazonFlex.rawValue
        guard flex, let snap, sensed == .amazonFlex || AppSense.isBlockPage(lines), !AppSense.isOrderCard(lines) else {
            lock.lock()
            readingBlocks = false
            // The page was left, not just a corner of it redrawn: its answer goes too.
            let left = band.upperBound - band.lowerBound >= 0.6 && lastPage != .other
            if left { lastPage = .other; lastList = ([], ""); blocks.closed() }
            lock.unlock()
            if left { onList?([], "") }
            return false
        }
        // Most of a Flex shift is a moving map. Only something that looks like offers is worth the whole screen.
        guard BlockReader.looksLikeOffers(lines) else {
            lock.lock()
            readingBlocks = false
            misses += 1
            // The page was left, not just a corner of it redrawn: its answer goes too.
            let left = band.upperBound - band.lowerBound >= 0.6 && lastPage != .other
            if left { lastPage = .other; lastList = ([], ""); blocks.closed() }
            stats.ocrRuns += 1
            stats.ocrMillisTotal += Date().timeIntervalSince(started) * 1000
            busy = false
            lock.unlock()
            if left { onList?([], "") }
            writeStats()
            return true
        }
        lock.lock(); readingBlocks = true; misses = 0; lock.unlock()
        // Half a list would pair times and pay wrongly.
        if band.upperBound - band.lowerBound < 0.99 {
            lines = (try? TextReader.lines(in: pixels, orientation: orientation, fast: fast)) ?? lines
        }
        let profile = (try? JSONDecoder().decode(DriverProfile.self, from: snap.profileJSON)) ?? DriverProfile()
        let found = BlockReader.blocks(lines)
        let ms = Date().timeIntervalSince(started) * 1000
        lock.lock()
        stats.ocrRuns += 1
        stats.ocrMillisTotal += ms
        stats.ocrMillisMax = max(stats.ocrMillisMax, ms)
        let best: Block?
        let page: FlexPage = found.isEmpty ? .other : BlockReader.isDetails(lines) ? .block : .list
        if page == .other { blocks.closed() }
        if BlockReader.isDetails(lines) {
            best = found.first.flatMap { blocks.opened($0, at: now) ? $0 : nil }
        } else {
            best = blocks.best(found, profile: profile, at: now)
        }
        if best != nil { stats.offers += 1 }
        // Silence must not look like a fault: the panel says what is on the list even when nothing is worth a sound.
        let list: (marks: [Verdict.Kind], note: String) = BlockReader.isDetails(lines) ? ([], "")
            : (BlockReader.verdicts(found, profile: profile), BlockReader.summary(found, profile: profile) ?? "")
        let changed = list != lastList || page != lastPage
        lastList = list
        lastPage = page
        busy = false
        lock.unlock()
        if changed { onList?(list.marks, list.note) }
        if let best {
            // The panel first: getting the voice ready can take a second or two.
            var text = Shared.OfferText(lines: best.lines, at: now)
            text.start = BlockReader.start(best, in: lines, now: now)
            text.station = BlockReader.isDetails(lines) ? BlockReader.address(lines) : nil
            text.owned = BlockReader.isOwn(lines) ? true : nil
            Shared.handOver(text)
            speak(best.offer(at: now), text, on: .amazonFlex, now: now)
            Shared.appendRecent(Shared.OfferText(lines: lines, at: now))
        }
        writeStats(force: best != nil)
        return true
    }

    private static func snapshot() -> Shared.ContextSnapshot? {
        (try? Data(contentsOf: Shared.snapshotURL)).flatMap { try? JSONDecoder().decode(Shared.ContextSnapshot.self, from: $0) }
    }

    // MARK: verdict without the app (the app may be asleep while the driver app is in front)

    private func area(_ lines: [String], _ snap: Shared.ContextSnapshot) -> String? {
        Areas.match(lines, areas: (try? JSONDecoder().decode(DriverProfile.self, from: snap.profileJSON))?.avoidAreas)
    }

    private func speak(_ offer: Offer, _ text: Shared.OfferText, on sensed: Platform?, now: Date) {
        guard let snap = Self.snapshot(), snap.speak else { return }
        var o = offer
        o.platform = sensed ?? Platform(rawValue: snap.platform) ?? .other
        o.avoid = area(text.lines, snap)
        func say(_ o: Offer) {
            speaker.say(ValueModel.extraVerdict(o, onto: text.onto) { Self.verdict($0, snap: snap, now: now) }, in: snap.voice)
        }
        guard let facts else { say(o); return }
        let known = o
        Task {
            var o = known
            o.facts = await facts(known, text)
            say(o)
        }
    }

    static func verdict(_ o: Offer, snap: Shared.ContextSnapshot, now: Date) -> Verdict {
        let profile = (try? JSONDecoder().decode(DriverProfile.self, from: snap.profileJSON)) ?? DriverProfile()
        let model = ValueModel()
        let pace = snap.pace?[o.isShop == true ? "shop" : "drive"] ?? 1
        guard snap.pro else { return model.decide(o, profile: profile, context: nil, pace: pace) }
        let cal = Calendar.current
        let wd = cal.component(.weekday, from: now), h = cal.component(.hour, from: now)
        let perHour = snap.perHour.indices.contains(wd) && snap.perHour[wd].indices.contains(h) ? snap.perHour[wd][h] : 15
        var ctx = MarketContext(opportunityPerHour: perHour,
                                regimeAProbability: profile.prop22 ? snap.regimeA[o.platform.prop22Group] ?? 0 : 0,
                                tipShareAboveFloor: snap.tipShare?[o.platform.prop22Group] ?? 1)
        ctx.pace = pace
        if let s = o.store { snap.stores?[StoreMemory.key(s)]?.apply(to: &ctx) }
        return model.decide(o, profile: profile, context: ctx)
    }

    // MARK: diagnostics

    private func writeStats(force: Bool = false) {
        lock.lock()
        let now = Date()
        guard force || now.timeIntervalSince(lastStatsWrite) >= 5 else { lock.unlock(); return }
        lastStatsWrite = now
        let mb = Self.footprintMB()
        stats.memoryMB = mb
        stats.memoryPeakMB = max(stats.memoryPeakMB, mb)
        stats.hottest = max(stats.hottest ?? 0, ProcessInfo.processInfo.thermalState.rawValue)
        stats.batteryNow = Self.battery()
        stats.updatedAt = now
        let snapshot = stats
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: Shared.statsURL, options: .atomic) }
    }

    private static func battery() -> Double? {
        let b = UIDevice.current.batteryLevel
        return b < 0 ? nil : Double(b)
    }

    /// Physical memory this process uses, the number iOS compares with the extension limit.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    // MARK: frames

    /// Usually 420f/420v frames, where plane 0 is luma. BGRA is a fallback.
    static func signature(_ pb: CVPixelBuffer) -> FrameSignature? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        if CVPixelBufferGetPlaneCount(pb) >= 1, let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
            return FrameSignature.sample(luma: base.assumingMemoryBound(to: UInt8.self),
                                         width: CVPixelBufferGetWidthOfPlane(pb, 0),
                                         height: CVPixelBufferGetHeightOfPlane(pb, 0),
                                         bytesPerRow: CVPixelBufferGetBytesPerRowOfPlane(pb, 0))
        }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        // BGRA: the green byte of each pixel is close to its brightness.
        return FrameSignature.sample(luma: base.assumingMemoryBound(to: UInt8.self) + 1,
                                     width: CVPixelBufferGetWidth(pb),
                                     height: CVPixelBufferGetHeight(pb),
                                     bytesPerRow: CVPixelBufferGetBytesPerRow(pb), pixelStride: 4)
    }
}
