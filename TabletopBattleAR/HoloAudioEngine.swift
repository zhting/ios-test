import AVFoundation
import Foundation

/// Procedural sci-fi holographic SFX generated in-memory as PCM buffers.
final class HoloAudioEngine {
    enum Cue {
        case deploy
        case retract
        case tick
        case tabSwitch
        case cast
    }

    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var format: AVAudioFormat?
    private var deployBuffer: AVAudioPCMBuffer?
    private var retractBuffer: AVAudioPCMBuffer?
    private var tickBuffer: AVAudioPCMBuffer?
    private var tabBuffer: AVAudioPCMBuffer?
    private var castBuffer: AVAudioPCMBuffer?
    private var nextPlayer = 0
    private var started = false
    private var prepared = false
    private(set) var enabled = true

    func prepareIfNeeded() {
        guard !prepared else { return }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        self.format = format
        deployBuffer = Self.makeDeploy(format: format)
        retractBuffer = Self.makeRetract(format: format)
        tickBuffer = Self.makeTick(format: format)
        tabBuffer = Self.makeTabSwitch(format: format)
        castBuffer = Self.makeCast(format: format)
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
        for _ in 0..<3 {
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
        case .deploy: buffer = deployBuffer
        case .retract: buffer = retractBuffer
        case .tick: buffer = tickBuffer
        case .tabSwitch: buffer = tabBuffer
        case .cast: buffer = castBuffer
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
        let buffers = [
            makeDeploy(format: format),
            makeRetract(format: format),
            makeTick(format: format),
            makeTabSwitch(format: format),
            makeCast(format: format)
        ]
        return buffers.allSatisfy { ($0?.frameLength ?? 0) > 100 }
    }

    private static func makeDeploy(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        render(format: format, duration: 0.34) { t, dur in
            let p = t / dur
            let env = sin(min(1, p * 5) * .pi * 0.5) * pow(max(0, 1 - p), 0.75)
            let freq = 260 + 980 * pow(p, 1.35)
            let harmonic = sin(2 * .pi * freq * t) * 0.55 + sin(2 * .pi * freq * 1.5 * t) * 0.25 + sin(2 * .pi * 1680 * t) * 0.12 * p
            return harmonic * env * 0.36
        }
    }

    private static func makeRetract(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        render(format: format, duration: 0.26) { t, dur in
            let p = t / dur
            let env = pow(max(0, 1 - p), 1.15)
            let freq = 1120 - 820 * pow(p, 0.85)
            return (sin(2 * .pi * freq * t) * 0.65 + sin(2 * .pi * freq * 0.5 * t) * 0.25) * env * 0.34
        }
    }

    private static func makeTick(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        render(format: format, duration: 0.065) { t, dur in
            let p = t / dur
            let env = exp(-p * 7.5)
            return (sin(2 * .pi * 1420 * t) * 0.6 + sin(2 * .pi * 2130 * t) * 0.35) * env * 0.30
        }
    }

    private static func makeTabSwitch(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        render(format: format, duration: 0.15) { t, dur in
            let p = t / dur
            let env = sin(min(1, p * 6) * .pi * 0.5) * exp(-p * 3.8)
            let freq = p < 0.45 ? 740.0 : 1180.0
            return (sin(2 * .pi * freq * t) * 0.65 + sin(2 * .pi * freq * 1.5 * t) * 0.25) * env * 0.32
        }
    }

    private static func makeCast(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        render(format: format, duration: 0.42) { t, dur in
            let p = t / dur
            let env = sin(min(1, p * 5) * .pi * 0.5) * pow(max(0, 1 - p), 0.9)
            let sweep = 180 + 720 * sin(p * .pi * 0.85)
            let chord = sin(2 * .pi * sweep * t) * 0.45
                + sin(2 * .pi * 523.25 * t) * 0.25 * p
                + sin(2 * .pi * 783.99 * t) * 0.22 * p
            return chord * env * 0.38
        }
    }

    private static func render(
        format: AVAudioFormat,
        duration: Double,
        sample: (Double, Double) -> Double
    ) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(duration * format.sampleRate)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return nil }
        buffer.frameLength = count
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        for i in 0..<Int(count) {
            let t = Double(i) / format.sampleRate
            channel[i] = Float(max(-0.95, min(0.95, sample(t, duration))))
        }
        return buffer
    }
}
