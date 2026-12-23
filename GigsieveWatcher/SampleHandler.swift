import CoreVideo
import Foundation
import ReplayKit

/// Broadcast Upload Extension (iOS 26 and earlier path). Hard memory limit ~50 MB, so it uses fast text
/// recognition only. All the work is in `WatchPipeline`; no image is ever stored or sent.
final class SampleHandler: RPBroadcastSampleHandler {
    private var pipeline: WatchPipeline?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        pipeline = WatchPipeline(source: .broadcast, fast: true)
    }

    override func broadcastFinished() {
        pipeline?.finish()
        pipeline = nil
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        pipeline?.process(pixels, orientation: Self.orientation(sampleBuffer))
    }

    private static func orientation(_ sb: CMSampleBuffer) -> CGImagePropertyOrientation {
        guard let n = CMGetAttachment(sb, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
              let o = CGImagePropertyOrientation(rawValue: n.uint32Value) else { return .up }
        return o
    }
}
