import AVFoundation
import Foundation
import OfferKit

/// Short spoken verdicts, used by the app and the broadcast extension. Ducks other audio (music, navigation)
/// while speaking and gives the volume back when done.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Nil language: the phone's own.
    func say(_ v: Verdict, in language: VoiceLanguage?) {
        let l = language ?? .best(for: Locale.preferredLanguages)
        say(v.spoken(in: l), in: l)
    }

    func say(_ sentence: String, in l: VoiceLanguage) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt,
                                                         options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: sentence)
        u.voice = AVSpeechSynthesisVoice(language: l.rawValue)
        u.rate = 0.55
        synth.speak(u)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
