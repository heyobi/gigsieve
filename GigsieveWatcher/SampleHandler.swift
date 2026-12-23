import AVFoundation
import CoreVideo
import Foundation
import OfferKit
import ReplayKit

/// Broadcast Upload Extension (iOS 26 and earlier path). Hard memory limit ~50 MB, so:
/// - look at most ~1.6 frames a second, and only build a 64×128 luma thumbnail;
/// - run fast OCR only when the screen changed, and only on the band that changed;
/// - hand over text lines (a few hundred bytes) to the app through the App Group. No image is ever stored or sent.
final class SampleHandler: RPBroadcastSampleHandler {
    private var gate = ChangeGate(minInterval: 0.6, threshold: 0.02)
    private let parser = OfferParser()
    private let queue = DispatchQueue(label: "watcher.ocr", qos: .userInitiated)
    private var busy = false
    private var lastOfferKey = ""

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {}
    override func broadcastFinished() {}

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, !busy else { return }
        let now = Date()
        guard gate.wantsFrame(at: now), let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        guard let sig = Self.signature(pixels), let band = gate.check(sig, at: now) else { return }
        busy = true
        let orientation = Self.orientation(sampleBuffer)
        queue.async { [weak self] in
            defer { self?.busy = false }
            guard let self else { return }
            autoreleasepool {
                guard let lines = try? TextReader.lines(in: pixels, orientation: orientation, fast: true, band: band),
                      let parsed = self.parser.parse(lines: lines, platform: .other, now: now),
                      parsed.confidence >= 0.6 else { return }
                let key = parsed.offer.dedupeKey
                guard key != self.lastOfferKey else { return }
                self.lastOfferKey = key
                Self.handOver(Shared.OfferText(lines: lines, at: now))
                self.announce(parsed.offer, now: now)
            }
        }
    }

    // MARK: verdict in the extension (the app may be asleep while the driver app is in front)

    private let synth = AVSpeechSynthesizer()
    private lazy var snapshot: Shared.ContextSnapshot? = {
        guard let data = try? Data(contentsOf: Shared.snapshotURL) else { return nil }
        return try? JSONDecoder().decode(Shared.ContextSnapshot.self, from: data)
    }()

    private func announce(_ offer: Offer, now: Date) {
        guard let snap = snapshot, snap.speak else { return }
        var o = offer
        o.platform = Platform(rawValue: snap.platform) ?? .other
        let profile = (try? JSONDecoder().decode(DriverProfile.self, from: snap.profileJSON)) ?? DriverProfile()
        let model = ValueModel()
        let verdict: Verdict
        if snap.pro {
            let cal = Calendar.current
            let wd = cal.component(.weekday, from: now), h = cal.component(.hour, from: now)
            let ctx = MarketContext(opportunityPerHour: snap.perHour[wd][h],
                                    regimeAProbability: profile.prop22 ? snap.regimeA[o.platform.prop22Group] ?? 0 : 0)
            verdict = model.verdict(o, profile: profile, context: ctx)
        } else {
            verdict = model.rulesVerdict(o, profile: profile)
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt,
                                                         options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: verdict.spoken)
        u.rate = 0.55
        synth.speak(u)
    }

    private static func signature(_ pb: CVPixelBuffer) -> FrameSignature? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        // ReplayKit delivers 420f/420v: plane 0 is luma.
        guard CVPixelBufferGetPlaneCount(pb) >= 1, let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return nil }
        return FrameSignature.sample(luma: base.assumingMemoryBound(to: UInt8.self),
                                     width: CVPixelBufferGetWidthOfPlane(pb, 0),
                                     height: CVPixelBufferGetHeightOfPlane(pb, 0),
                                     bytesPerRow: CVPixelBufferGetBytesPerRowOfPlane(pb, 0))
    }

    private static func orientation(_ sb: CMSampleBuffer) -> CGImagePropertyOrientation {
        guard let n = CMGetAttachment(sb, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
              let o = CGImagePropertyOrientation(rawValue: n.uint32Value) else { return .up }
        return o
    }

    private static func handOver(_ text: Shared.OfferText) {
        guard let data = try? JSONEncoder().encode(text) else { return }
        try? data.write(to: Shared.offerURL, options: .atomic)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(Shared.offerNotification as CFString), nil, nil, true)
    }
}
