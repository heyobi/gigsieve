import CoreMedia
import Foundation
import OfferKit
import UIKit
#if !targetEnvironment(simulator)
import ScreenCaptureKit
#else
import CoreImage
#endif

enum WatchState {
    case running
    case stopped(error: String?)
}

#if !targetEnvironment(simulator)
/// iOS 27 path: the app captures the screen itself after the driver agrees in the system picker.
/// Runs in the app process (background mode `screen-capture`), so there is no 50 MB extension limit.
@available(iOS 27.0, *)
final class ScreenWatcher: NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    private let onState: (WatchState) -> Void
    var onPlatform: (Platform) -> Void = { _ in }
    var facts: ((Offer, Shared.OfferText) async -> Offer.Facts?)?
    var onHint: (String) -> Void = { _ in }
    var onList: ([Verdict.Kind], String) -> Void = { _, _ in }
    private let frames = DispatchQueue(label: "gigsieve.watch.frames", qos: .userInitiated)
    private var stream: SCStream?
    private var pipeline: WatchPipeline?
    /// What the driver chose to share. Kept so that capture can go on after iOS interrupted it.
    private var filter: SCContentFilter?
    private var resuming: Task<Void, Never>?
    private var startedAt = Date.distantPast
    private var quickStops = 0

    init(onState: @escaping (WatchState) -> Void) {
        self.onState = onState
        super.init()
        SCContentSharingPicker.shared.add(self)
        let c = NotificationCenter.default
        c.addObserver(self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification, object: nil)
        c.addObserver(self, selector: #selector(cameBack), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    deinit { SCContentSharingPicker.shared.remove(self) }

    @objc private func left() { pipeline?.setOwnScreen(false) }
    @objc private func cameBack() { pipeline?.setOwnScreen(true) }

    @MainActor
    func start() {
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.showsMicrophoneControl = false
        config.showsCameraControl = false
        picker.defaultConfiguration = config
        picker.isActive = true
        picker.present()
    }

    /// Closed eye: capture stays allowed, but nothing is looked at.
    @MainActor
    func setPaused(_ p: Bool) { pipeline?.setPaused(p) }

    @MainActor
    func stop() {
        let s = stream
        finish(error: nil)
        Task { try? await s?.stopCapture() }
    }

    private func finish(error: String?) {
        resuming?.cancel()
        resuming = nil
        filter = nil
        stream = nil
        if let error { Shared.logStop(error) }
        pipeline?.finish(reason: error)
        pipeline = nil
        onState(.stopped(error: error))
    }

    @MainActor
    private func begin(_ filter: SCContentFilter) async {
        self.filter = filter
        quickStops = 0
        do { try await capture(filter); onState(.running) } catch { finish(error: error.localizedDescription) }
    }

    /// Starts a stream. The pipeline of an interrupted one goes on, with everything it knows about the shift.
    @MainActor
    private func capture(_ filter: SCContentFilter) async throws {
        let config = SCStreamConfiguration()
        // Three quarters of the native pixels: sharper small digits than half, still light on heat and memory.
        let native = UIScreen.main.nativeBounds.size
        config.width = Int(native.width * 0.75)
        config.height = Int(native.height * 0.75)
        // iOS has no frame rate or pixel format setting: WatchPipeline skips frames and reads either format.
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames)
        let p = pipeline ?? WatchPipeline(source: .inApp, fast: false)
        p.onPlatform = onPlatform
        p.facts = facts
        p.onHint = onHint
        p.onList = onList
        p.setOwnScreen(UIApplication.shared.applicationState != .background)
        pipeline = p
        stream = s
        try await s.startCapture()
        startedAt = Date()
    }

    /// iOS ended the capture, not the driver: a call, the camera, a locked phone. Try to go on with the same choice for
    /// the half minute an app may still run without it. If iOS refuses, the driver is told and has to choose again.
    @MainActor
    private func resume(after error: NSError) {
        resuming?.cancel()
        stream = nil
        let why = "iOS stopped it: \(error.localizedDescription) (\(error.code))"
        quickStops = Date().timeIntervalSince(startedAt) < 60 ? quickStops + 1 : 0
        guard let filter, quickStops < 4 else { finish(error: why); return }
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        id = app.beginBackgroundTask(withName: "resume") { app.endBackgroundTask(id); id = .invalid }
        resuming = Task { @MainActor in
            defer { if id != .invalid { app.endBackgroundTask(id) } }
            for wait in [0.5, 1.5, 3, 5, 7] {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                do {
                    try await capture(filter)
                    guard !Task.isCancelled else { return }
                    resuming = nil
                    pipeline?.resumed()
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    stream = nil
                }
            }
            guard !Task.isCancelled else { return }
            finish(error: why)
        }
    }

    // MARK: picker

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            // iOS cannot change the filter of a running stream, so a new choice starts a new one.
            self.resuming?.cancel()
            self.resuming = nil
            if let current = self.stream {
                self.stream = nil
                self.pipeline?.finish()
                self.pipeline = nil
                try? await current.stopCapture()
            }
            await self.begin(filter)
        }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {}

    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        onState(.stopped(error: error.localizedDescription))
    }

    // MARK: stream

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Idle frames carry no image buffer.
        guard type == .screen, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        pipeline?.process(pixels, orientation: .up)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            let e = error as NSError
            // -3817: the driver ended it with iOS's own stop button.
            if e.code == -3817 { self.finish(error: nil) } else { self.resume(after: e) }
        }
    }
}
#else
/// The simulator SDK has no ScreenCaptureKit. With the launch argument `-fakewatch` (PanelTests) drawn offer cards are
/// fed to the real pipeline instead: everything after the capture itself runs as on a phone.
@available(iOS 27.0, *)
final class ScreenWatcher {
    private let onState: (WatchState) -> Void
    var onPlatform: (Platform) -> Void = { _ in }
    var facts: ((Offer, Shared.OfferText) async -> Offer.Facts?)?
    var onHint: (String) -> Void = { _ in }
    var onList: ([Verdict.Kind], String) -> Void = { _, _ in }
    private var pipeline: WatchPipeline?
    private var feed: Task<Void, Never>?
    private var background = UIBackgroundTaskIdentifier.invalid

    init(onState: @escaping (WatchState) -> Void) { self.onState = onState }

    @MainActor
    func start() {
        guard ProcessInfo.processInfo.arguments.contains("-fakewatch") else {
            onState(.stopped(error: "Screen watching needs a real iPhone."))
            return
        }
        let p = WatchPipeline(source: .inApp, fast: false)
        p.onPlatform = onPlatform
        p.facts = facts
        p.onHint = onHint
        p.onList = onList
        pipeline = p
        // Stands in for the screen-capture background mode: about 30 seconds in the background.
        background = UIApplication.shared.beginBackgroundTask(withName: "fakewatch")
        onState(.running)
        feed = Task.detached {
            let list = ProcessInfo.processInfo.arguments.contains("-flexlist")
            let map = Self.buffer(CardRenderer.screen(nil)), offer = Self.buffer(CardRenderer.screen(list ? SampleCard.flexList : SampleCard.all[0]))
            let t0 = Date(), quiet: TimeInterval = ProcessInfo.processInfo.arguments.contains("-lateoffer") ? 300 : 8
            while !Task.isCancelled {
                if let b = Date().timeIntervalSince(t0) < quiet ? map : offer { p.process(b, orientation: .up) }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }

    @MainActor
    func stop() {
        feed?.cancel()
        pipeline?.finish()
        pipeline = nil
        onState(.stopped(error: nil))
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    @MainActor
    func setPaused(_ p: Bool) { pipeline?.setPaused(p) }

    private static func buffer(_ image: CGImage?) -> CVPixelBuffer? {
        guard let image else { return nil }
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
        guard let b else { return nil }
        CIContext().render(CIImage(cgImage: image), to: b)
        return b
    }
}
#endif
