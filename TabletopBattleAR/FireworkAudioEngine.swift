import AVFoundation
import Foundation

/// Procedural fireworks sound effects synthesized in-memory (no bundled audio files).
final class FireworkAudioEngine {
    enum Cue {
        case loadPop
        case fuseSizzle
        case launchWhoosh
        case burstBoom
    }

    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var format: AVAudioFormat?
    private var loadPopBuffer: AVAudioPCMBuffer?
    private var fuseBuffer: AVAudioPCMBuffer?
    private var launchBuffer: AVAudioPCMBuffer?
    private var burstBuffer: AVAudioPCMBuffer?
    private var nextPlayer = 0
    private var started = false
    private var prepared = false
    private(set) var enabled = true

    func prepareIfNeeded() {
        guard !prepared else { return }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        self.format = format
        loadPopBuffer = Self.makeLoadPop(format: format)
        fuseBuffer = Self.makeFuseSizzle(format: format)
        launchBuffer = Self.makeLaunchWhoosh(format: format)
        burstBuffer = Self.makeBurstBoom(format: format)
        prepared = true
    }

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
        var nodes: [AVAudioPlayerNode] = []
        for _ in 0..<6 {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: mixer, format: format)
            nodes.append(node)
        }

        do {
            try engine.start()
            self.engine = engine
            self.players = nodes
            self.started = true
        } catch {
            self.engine = nil
            self.players = []
            self.started = false
        }
    }

    func stop() {
        for node in players {
            node.stop()
        }
        engine?.stop()
        engine = nil
        players = []
        started = false
    }

    func setEnabled(_ on: Bool) {
        enabled = on
    }

    func play(_ cue: Cue) {
        guard enabled, started, !players.isEmpty else { return }
        let buffer: AVAudioPCMBuffer?
        switch cue {
        case .loadPop: buffer = loadPopBuffer
        case .fuseSizzle: buffer = fuseBuffer
        case .launchWhoosh: buffer = launchBuffer
        case .burstBoom: buffer = burstBuffer
        }
        guard let buffer else { return }
        let player = players[nextPlayer % players.count]
        nextPlayer += 1
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
    }

    static func smokeTestBuffers() -> Bool {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return false }
        let list = [
            makeLoadPop(format: format),
            makeFuseSizzle(format: format),
            makeLaunchWhoosh(format: format),
            makeBurstBoom(format: format)
        ]
        return list.allSatisfy { ($0?.frameLength ?? 0) > 100 }
    }

    private static func makeLoadPop(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        render(format: format, duration: 0.14) { t, dur, _ in
            let p = t / dur
            let env = sin(min(1, p * 8) * .pi * 0.5) * exp(-p * 6.5)
            let freq = 340 + 480 * pow(p, 0.7)
            return sin(2 * .pi * freq * t) * env * 0.42
        }
    }

    private static func makeFuseSizzle(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        var hpPrev: Double = 0
        return render(format: format, duration: 0.85) { t, dur, noise in
            let p = t / dur
            let env = sin(min(1, p * 10) * .pi * 0.5) * (0.7 + 0.3 * p)
            let hp = noise - hpPrev * 0.82
            hpPrev = noise
            let sputter = (sin(2 * .pi * 43 * t) > 0.55 || sin(2 * .pi * 71 * t) > 0.65) ? 1.55 : 0.72
            return hp * env * sputter * 0.24
        }
    }

    private static func makeLaunchWhoosh(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        var lp: Double = 0
        return render(format: format, duration: 0.92) { t, dur, noise in
            let p = t / dur
            let env = sin(min(1, p * 12) * .pi * 0.5) * pow(max(0, 1 - p), 0.75)
            lp = lp * 0.76 + noise * 0.24
            let hpNoise = noise - lp
            let whistleFreq = 1150 + 1850 * pow(p, 0.85) - 600 * pow(p, 2.2)
            let whistle = sin(2 * .pi * whistleFreq * t) * 0.28 * pow(max(0, 1 - p * 0.8), 0.6)
            return (hpNoise * 0.42 + lp * 0.22 + whistle) * env * 0.55
        }
    }

    private static func makeBurstBoom(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        var lp: Double = 0
        return render(format: format, duration: 1.45) { t, dur, noise in
            let p = t / dur
            // Initial chest-thump firework mortar shell explosion
            let boomEnv = exp(-t * 5.2)
            let subFreq = 108 * exp(-t * 3.8) + 34
            let sub = sin(2 * .pi * subFreq * t) * boomEnv * 0.65
            lp = lp * 0.88 + noise * 0.12
            let blastNoise = lp * exp(-t * 4.4) * 0.72

            // Secondary high-frequency star crackles raining down after main burst
            var crackle = 0.0
            if t > 0.16 && t < 1.32 {
                let density = max(0, 1 - (t - 0.16) / 1.16)
                let gate = sin(t * 217) * sin(t * 541) * sin(t * 1193)
                if abs(gate) > 0.64 {
                    crackle = noise * density * 0.42
                }
            }
            let fade = min(1, (1 - p) * 10)
            return (sub + blastNoise + crackle) * fade * 0.78
        }
    }

    private static func render(
        format: AVAudioFormat,
        duration: Double,
        sample: (Double, Double, Double) -> Double
    ) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(duration * format.sampleRate)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return nil }
        buffer.frameLength = count
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        var seed: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<Int(count) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let rand = Double(Int64(bitPattern: seed) >> 33) / Double(Int32.max)
            let t = Double(i) / format.sampleRate
            channel[i] = Float(max(-0.96, min(0.96, sample(t, duration, rand))))
        }
        return buffer
    }
}
