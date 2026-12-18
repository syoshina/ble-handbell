import AVFoundation

enum BellTimbre: String, CaseIterable {
    case standard, soft

    func label(english: Bool) -> String {
        switch self {
        case .standard: return english ? "Standard" : "標準"
        case .soft: return english ? "Soft" : "やわらかい"
        }
    }
}

enum ThereminTimbre: String, CaseIterable {
    case standard, glide

    func label(english: Bool) -> String {
        switch self {
        case .standard: return english ? "Standard" : "標準"
        case .glide: return english ? "Glide" : "なめらか"
        }
    }
}

@MainActor
final class BellSoundEngine {
    private let engine = AVAudioEngine()
    private var voices: [AVAudioPlayerNode] = []
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var buffers: [BellTimbre: [BellNote: AVAudioPCMBuffer]] = [:]
    private var timbre = BellTimbre.standard
    private let sustainedVoice = AVAudioPlayerNode()
    private var sustainedBuffers: [BellNote: AVAudioPCMBuffer] = [:]
    private var sustainedNote: BellNote?
    private var nextVoice = 0
    private var volume: Float = 0.8

    func setVolume(_ volume: Float) {
        self.volume = volume
        if !voices.isEmpty { engine.mainMixerNode.outputVolume = volume }
    }

    func setBellTimbre(_ timbre: BellTimbre) {
        self.timbre = timbre
        if !voices.isEmpty { prepareBellBuffers() }
    }

    private func prepareBellBuffers() {
        guard buffers[timbre] == nil else { return }
        buffers[timbre] = Dictionary(uniqueKeysWithValues: BellNote.allCases.map { note in
            (note, Self.makeBuffer(frequency: note.frequency, format: format, timbre: timbre))
        })
    }

    func prepare() throws {
        if voices.isEmpty { configure() }
        guard !engine.isRunning else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        engine.prepare()
        try engine.start()
    }

    func play(_ note: BellNote) throws {
        try prepare()
        guard let buffer = buffers[timbre]?[note] else { return }

        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !voice.isPlaying { voice.play() }
    }

    func sustain(_ note: BellNote, timbre: ThereminTimbre) throws -> Bool {
        if sustainedNote == note, sustainedVoice.isPlaying, engine.isRunning { return false }
        try prepare()
        guard let buffer = sustainedBuffers[note] else { return false }
        if timbre == .glide, let previous = sustainedNote, previous != note, sustainedVoice.isPlaying {
            let transition = Self.makeGlide(from: previous.frequency, to: note.frequency, format: format)
            sustainedVoice.scheduleBuffer(transition, at: nil, options: .interrupts)
            sustainedVoice.scheduleBuffer(buffer, at: nil, options: .loops)
        } else {
            sustainedVoice.scheduleBuffer(buffer, at: nil, options: [.loops, .interrupts])
        }
        if !sustainedVoice.isPlaying { sustainedVoice.play() }
        sustainedNote = note
        return true
    }

    func stopSustainedTone() {
        guard sustainedNote != nil else { return }
        sustainedVoice.stop()
        sustainedNote = nil
    }

    func stopBells() {
        for voice in voices { voice.stop() }
    }

    func suspend() {
        guard !voices.isEmpty else { return }
        stopBells()
        stopSustainedTone()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func configure() {
        prepareBellBuffers()
        for note in BellNote.allCases {
            sustainedBuffers[note] = Self.makeSustainedBuffer(frequency: note.frequency, format: format)
        }
        for _ in 0..<8 {
            let voice = AVAudioPlayerNode()
            engine.attach(voice)
            engine.connect(voice, to: engine.mainMixerNode, format: format)
            voices.append(voice)
        }
        engine.attach(sustainedVoice)
        engine.connect(sustainedVoice, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
    }

    private static func makeSustainedBuffer(frequency: Double, format: AVAudioFormat) -> AVAudioPCMBuffer {
        // Whole periods make the repeated waveform continuous at the loop boundary.
        let cycles = (frequency * 0.5).rounded()
        let count = AVAudioFrameCount((format.sampleRate * cycles / frequency).rounded())
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let samples = buffer.floatChannelData![0]
        for frame in 0..<Int(count) {
            let phase = 2 * Double.pi * cycles * Double(frame) / Double(count)
            samples[frame] = sustainedSample(phase: phase)
        }
        return buffer
    }

    private static func sustainedSample(phase: Double) -> Float {
        Float(0.09 * sin(phase) + 0.015 * sin(2 * phase))
    }

    private static func makeGlide(from start: Double, to end: Double, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let count = AVAudioFrameCount(format.sampleRate * 0.09)
        let duration = Double(count) / format.sampleRate
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let samples = buffer.floatChannelData![0]
        let totalCycles = duration * (start + end) / 2
        let correction = totalCycles.rounded() - totalCycles

        for frame in 0..<Int(count) {
            let t = Double(frame) / Double(count)
            // Integrate a smooth pitch curve and land on a whole cycle for the loop.
            let cycles = duration * (start * t + (end - start) * (pow(t, 3) - pow(t, 4) / 2))
                + correction * t * t * (3 - 2 * t)
            let attack = min(t * duration / 0.004, 1)
            samples[frame] = sustainedSample(phase: 2 * .pi * cycles) * Float(attack)
        }
        return buffer
    }

    private static func makeBuffer(frequency: Double, format: AVAudioFormat, timbre: BellTimbre) -> AVAudioPCMBuffer {
        let duration: Double
        let attackTime: Double
        let partials: [(ratio: Double, gain: Double, decay: Double)]
        switch timbre {
        case .standard:
            duration = 1.80
            attackTime = 0.003
            partials = [
                (1, 1.0, 0.40), (2.0, 0.38, 0.27), (2.41, 0.38, 0.22),
                (3.0, 0.28, 0.16), (4.16, 0.24, 0.13), (5.43, 0.14, 0.09)
            ]
        case .soft:
            duration = 1.35
            attackTime = 0.010
            partials = [
                (1, 1.0, 0.34), (2.0, 0.18, 0.16), (2.41, 0.08, 0.12),
                (3.0, 0.05, 0.09), (4.16, 0.02, 0.06)
            ]
        }

        let count = AVAudioFrameCount(format.sampleRate * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let samples = buffer.floatChannelData![0]
        let headroom = 0.11 / partials.reduce(0) { $0 + $1.gain }

        for frame in 0..<Int(count) {
            let time = Double(frame) / format.sampleRate
            let attack = min(time / attackTime, 1)
            let release = min((duration - time) / 0.06, 1)
            let tone = partials.reduce(0.0) { sum, partial in
                sum + partial.gain * exp(-time / partial.decay)
                    * sin(2 * .pi * frequency * partial.ratio * time)
            }
            samples[frame] = Float(tone * attack * release * headroom)
        }
        return buffer
    }
}
