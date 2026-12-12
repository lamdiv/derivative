import AVFoundation

/// Small synthesized sounds for the welcome: a warm chime when it opens, a
/// soft tick between steps, and a rising flourish at the end. Generated in
/// code so there are no audio files to ship. Quiet, and silent when the Mac is muted.
@MainActor final class WelcomeSound {
    static let shared = WelcomeSound()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    private var started = false
    private init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.5
    }
    private func start() -> Bool {
        if started { return true }
        do { try engine.start(); player.play(); started = true } catch { return false }
        return true
    }
    func stop() { if started { player.stop(); engine.stop(); started = false } }

    /// Opening: a soft major-seventh bloom.
    func chime() { play([(0, 523.25), (0.07, 659.25), (0.14, 783.99), (0.21, 987.77)], length: 2.4, decay: 1.6, gain: 0.16) }
    /// Moving between steps: one gentle glassy tick.
    func step(_ index: Int) {
        let scale: [Double] = [659.25, 739.99, 830.61, 987.77, 1108.73]
        play([(0, scale[min(index, scale.count - 1)])], length: 0.5, decay: 0.18, gain: 0.10)
    }
    /// Choosing something (a color, a browser).
    func tap() { play([(0, 1318.51)], length: 0.25, decay: 0.07, gain: 0.06) }
    /// Finishing: a quick rising arpeggio.
    func finish() { play([(0, 523.25), (0.06, 659.25), (0.12, 783.99), (0.18, 1046.5), (0.24, 1318.51)], length: 1.8, decay: 0.9, gain: 0.13) }

    private func play(_ notes: [(start: Double, frequency: Double)], length: Double, decay: Double, gain: Float) {
        guard start() else { return }
        let rate = format.sampleRate, frames = AVAudioFrameCount(length * rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        buffer.frameLength = frames
        let left = buffer.floatChannelData![0], right = buffer.floatChannelData![1]
        for frame in 0..<Int(frames) {
            let t = Double(frame) / rate
            var sample = 0.0
            for note in notes where t >= note.start {
                let local = t - note.start
                // Bell-like: a fast attack, exponential decay, and a quiet octave partial.
                let envelope = min(1, local / 0.006) * exp(-local / decay)
                let tone = sin(2 * .pi * note.frequency * local) + 0.3 * sin(4 * .pi * note.frequency * local) * exp(-local / (decay * 0.4))
                sample += tone * envelope
            }
            let value = Float(sample) * gain
            left[frame] = value; right[frame] = value
        }
        player.scheduleBuffer(buffer, at: nil, options: [])
    }
}
