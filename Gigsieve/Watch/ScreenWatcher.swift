import CoreMedia
import Foundation
import UIKit
#if !targetEnvironment(simulator)
import ScreenCaptureKit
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
    private let frames = DispatchQueue(label: "gigsieve.watch.frames", qos: .userInitiated)
    private var stream: SCStream?
    private var pipeline: WatchPipeline?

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
        stream = nil
        pipeline?.finish()
        pipeline = nil
        onState(.stopped(error: error))
    }

    @MainActor
    private func begin(_ filter: SCContentFilter) async {
        let config = SCStreamConfiguration()
        // Three quarters of the native pixels: sharper small digits than half, still light on heat and memory.
        let native = UIScreen.main.nativeBounds.size
        config.width = Int(native.width * 0.75)
        config.height = Int(native.height * 0.75)
        // iOS has no frame rate or pixel format setting: WatchPipeline skips frames and reads either format.
        do {
            let s = SCStream(filter: filter, configuration: config, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames)
            let p = WatchPipeline(source: .inApp, fast: false)
            p.setOwnScreen(UIApplication.shared.applicationState != .background)
            pipeline = p
            stream = s
            try await s.startCapture()
            onState(.running)
        } catch {
            finish(error: error.localizedDescription)
        }
    }

    // MARK: picker

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            // iOS cannot change the filter of a running stream, so a new choice starts a new one.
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
            self.finish(error: error.localizedDescription)
        }
    }
}
#else
/// The simulator SDK has no ScreenCaptureKit; the demo cards cover the rest of the pipeline there.
@available(iOS 27.0, *)
final class ScreenWatcher {
    private let onState: (WatchState) -> Void
    init(onState: @escaping (WatchState) -> Void) { self.onState = onState }
    func start() { onState(.stopped(error: "Screen watching needs a real iPhone.")) }
    func stop() { onState(.stopped(error: nil)) }
    func setPaused(_ p: Bool) {}
}
#endif
