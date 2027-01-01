import AVFoundation
import Foundation

@MainActor
final class LivePortraitLocalSpeech {
    private lazy var synthesizer = AVSpeechSynthesizer()
    private var warmedVoice: String?
    private var recording: SpeechRecording?
    var isRendering: Bool { recording != nil }

    func prewarm() {
        guard VoiceTTSPrefs.enabled, VoiceTTSPrefs.provider == .local, !isRendering else { return }
        let id = VoiceTTSPrefs.localVoice
        guard warmedVoice != id, let voice = AVSpeechSynthesisVoice(identifier: id) else { return }
        // Load the selected voice while the portrait loads. The silent buffer
        // goes only to the write callback, never to the audio output.
        let silence = AVSpeechUtterance(string: " ")
        silence.voice = voice
        warmedVoice = id
        synthesizer.write(silence) { _ in }
    }

    func render(_ utterance: AVSpeechUtterance, completion: @escaping @MainActor (Data?) -> Void) {
        let request = SpeechRecording()
        recording = request
        warmedVoice = utterance.voice?.identifier
        request.render(utterance, with: synthesizer) { [weak self] data in
            guard let self, self.recording === request else { return }
            self.recording = nil
            completion(data)
        }
    }

    func stop() {
        guard isRendering else { return }
        recording = nil
        synthesizer.stopSpeaking(at: .immediate)
    }
}

/// The reusable synthesizer sends each utterance to its own serial buffer callback.
/// Keep the samples in memory so cancelling a request never leaves a partial file.
private final class SpeechRecording {
    private var samples = Data()
    private var rate: UInt32 = 0
    private var finished = false

    func render(_ utterance: AVSpeechUtterance, with synth: AVSpeechSynthesizer,
                completion: @escaping @MainActor (Data?) -> Void) {
        synth.write(utterance) { [self] buffer in
            guard !finished else { return }
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                finished = true
                let audio = samples.isEmpty ? nil : wrapPCM16AsWAV(samples, sampleRate: rate)
                Task { @MainActor in completion(audio) }
                return
            }
            let frequency = UInt32(pcm.format.sampleRate)
            guard pcm.format.channelCount == 1, rate == 0 || rate == frequency else {
                finished = true
                Task { @MainActor in completion(nil) }
                return
            }
            let count = Int(pcm.frameLength)
            if let values = pcm.floatChannelData?[0] {
                let input = UnsafeBufferPointer(start: values, count: count)
                let output = input.map { Int16(clamping: Int(($0 * 32768).rounded())).littleEndian }
                output.withUnsafeBytes { samples.append(contentsOf: $0) }
            } else if let values = pcm.int16ChannelData?[0] {
                if Int16(1).littleEndian == 1 {
                    samples.append(contentsOf: UnsafeRawBufferPointer(start: values, count: count * 2))
                } else {
                    let input = UnsafeBufferPointer(start: values, count: count)
                    let output = input.map(\.littleEndian)
                    output.withUnsafeBytes { samples.append(contentsOf: $0) }
                }
            } else {
                finished = true
                Task { @MainActor in completion(nil) }
                return
            }
            rate = frequency
        }
    }
}
