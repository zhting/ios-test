import AVFoundation
import Foundation

/// Procedural slap SFX. Starts lazily when the slap scene appears.
final class SlapAudioEngine {
    private var engine: AVAudioEngine?
    private var mixer: AVAudioMixerNode?
    private var players: [AVAudioPlayerNode] = []
    private var slapPlayer: AVAudioPlayerNode?
    private var painPlayer: AVAudioPlayerNode?
    private var pendingPain: DispatchWorkItem?
    private var format: AVAudioFormat?
    private var slapBuffer: AVAudioPCMBuffer?
    private var painBuffers: [String: AVAudioPCMBuffer] = [:]
    private var painPicker = SlapPainPicker()
    private var nextPlayer = 0
    private(set) var lastPainName: String?
    private(set) var slapTriggerCount = 0
    private(set) var enabled = true
    private var started = false
    private var prepared = false

    func start() {
        guard !started else { return }
        prepareIfNeeded()
        guard let format else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            guard session.sampleRate > 0, session.outputNumberOfChannels > 0 else {
                started = false
                return
            }
        } catch {
            started = false
            return
        }

        let engine = AVAudioEngine()
        let mixer = engine.mainMixerNode
        let slapNode = AVAudioPlayerNode()
        let painNode = AVAudioPlayerNode()
        engine.attach(slapNode)
        engine.attach(painNode)
        engine.connect(slapNode, to: mixer, format: format)
        engine.connect(painNode, to: mixer, format: format)
        let players = [slapNode, painNode]
        slapPlayer = slapNode
        painPlayer = painNode
        do {
            try engine.start()
        } catch {
            started = false
            return
        }
        self.engine = engine
        self.mixer = mixer
        self.players = players
        mixer.outputVolume = enabled ? 1.0 : 0
        started = true
        players.forEach { $0.play() }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        mixer?.outputVolume = on ? 1.0 : 0
    }

    func stop() {
        pendingPain?.cancel()
        pendingPain = nil
        players.forEach { $0.stop() }
        engine?.stop()
        engine = nil
        mixer = nil
        players = []
        slapPlayer = nil
        painPlayer = nil
        started = false
    }

    func playSlap(_ force: SlapForceTier, speedFactor: Float = 0.6) {
        slapTriggerCount += 1
        if started, engine?.isRunning != true {
            started = false
            start()
        }
        guard enabled, started else { return }
        let factor = min(max(speedFactor, 0.25), 1)
        let volume = 0.85 + factor * 0.10
        restart(player: slapPlayer, buffer: slapBuffer, volume: min(volume, 0.95), rate: 1.0)
        let clip = painPicker.next(force: force)
        lastPainName = clip.name
        let pitch = Float.random(in: 0.96...1.02)
        pendingPain?.cancel()
        painPlayer?.stop()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restart(player: self.painPlayer, buffer: self.painBuffers[clip.name], volume: 1.0, rate: pitch)
        }
        pendingPain = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.105, execute: work)
    }

    private func ensureEngineRunning() {
        if started, engine?.isRunning == true { return }
        started = false
        start()
    }

    private func restart(player: AVAudioPlayerNode?, buffer: AVAudioPCMBuffer?, volume: Float, rate: Float) {
        guard let player, let buffer else { return }
        player.stop()
        player.volume = volume
        player.rate = rate
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
    }

    static func smokeTestBuffers() -> Bool {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return false }
        return makeSlap(format: format) != nil && SlapPainVoice.allClipsLoad()
    }

    static func smokeTestPainPicker() -> Bool {
        var picker = SlapPainPicker()
        var last: String?
        for index in 0..<16 {
            let force: SlapForceTier = index % 3 == 0 ? .light : (index % 3 == 1 ? .medium : .heavy)
            let clip = picker.next(force: force)
            if clip.name == last { return false }
            last = clip.name
        }
        return SlapPainVoice.clips.count >= 6
    }

    private func play(_ buffer: AVAudioPCMBuffer?, volume: Float, rate: Float) {
        guard let buffer, !players.isEmpty else { return }
        let player = players[nextPlayer % players.count]
        nextPlayer += 1
        player.volume = volume
        player.rate = rate
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        if !player.isPlaying {
            player.play()
        }
    }

    private func prepareIfNeeded() {
        guard !prepared else { return }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        self.format = format
        if let url = Bundle.main.url(forResource: "slap_palm", withExtension: "wav") {
            slapBuffer = Self.loadBuffer(url: url, format: format)
        }
        if slapBuffer == nil {
            slapBuffer = Self.makeSlap(format: format)
        }
        for clip in SlapPainVoice.clips {
            if let url = SlapPainVoice.bundledURL(named: clip.name),
               let buffer = Self.loadBuffer(url: url, format: format) {
                painBuffers[clip.name] = buffer
            }
        }
        prepared = true
    }

    private static func loadBuffer(url: URL, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
            return nil
        }
        do {
            try file.read(into: source)
        } catch {
            return nil
        }
        if file.processingFormat.sampleRate == format.sampleRate, file.processingFormat.channelCount == format.channelCount {
            return source
        }
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return source }
        let ratio = format.sampleRate / file.processingFormat.sampleRate
        let outFrames = AVAudioFrameCount(Double(frames) * ratio) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outFrames) else { return source }
        var consumed = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return source
        }
        return error == nil ? converted : source
    }

    /// Crisp palm-on-cheek smack: short noise transient plus a low-mid thud.
    private static func makeSlap(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        makeBuffer(format: format, duration: 0.16) { t, i in
            let noise = hashNoise(i)
            let smack = noise * exp(-t * 92) * 0.78
            let crack = noise * exp(-t * 160) * 0.34
            let thud = sin(2 * .pi * (118 - t * 40) * t) * exp(-t * 18) * 0.46
            let flesh = sin(2 * .pi * 210 * t) * exp(-t * 28) * 0.18
            return (smack + crack + thud + flesh) * 0.92
        }
    }

    private static func hashNoise(_ i: Int) -> Float {
        var x = UInt32(truncatingIfNeeded: i &* 1_103_515_245 &+ 12_345)
        x ^= x >> 16
        return Float(Int(x % 2001) - 1000) / 1000
    }

    private static func makeBuffer(
        format: AVAudioFormat,
        duration: Float,
        sample: (Float, Int) -> Float
    ) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(duration * Float(format.sampleRate))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        for i in 0..<Int(frames) {
            let t = Float(i) / Float(format.sampleRate)
            channel[i] = max(-1, min(1, sample(t, i)))
        }
        return buffer
    }
}
