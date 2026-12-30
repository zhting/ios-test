import AVFoundation
import Foundation

/// Procedural tactical SFX generated as PCM buffers — no external audio files.
final class TacticalAudio {
    enum Cue {
        case rifle
        case burst
        case explosion
        case boom
        case roll
        case strafe
        case whistle
        case ricochet
    }

    private var engine: AVAudioEngine?
    private var mixer: AVAudioMixerNode?
    private var players: [AVAudioPlayerNode] = []
    private var dronePlayer: AVAudioPlayerNode?
    private var format: AVAudioFormat?
    private var rifleBuffer: AVAudioPCMBuffer?
    private var burstBuffer: AVAudioPCMBuffer?
    private var explosionBuffer: AVAudioPCMBuffer?
    private var boomBuffer: AVAudioPCMBuffer?
    private var rollBuffer: AVAudioPCMBuffer?
    private var strafeBuffer: AVAudioPCMBuffer?
    private var whistleBuffer: AVAudioPCMBuffer?
    private var ricochetBuffer: AVAudioPCMBuffer?
    private var humBuffer: AVAudioPCMBuffer?
    private var nextPlayer = 0
    private(set) var enabled = true
    private var started = false
    private var prepared = false

    func prepareIfNeeded() {
        guard !prepared else { return }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        self.format = format
        rifleBuffer = Self.makeRifle(format: format)
        burstBuffer = Self.makeBurst(format: format)
        explosionBuffer = Self.makeExplosion(format: format)
        boomBuffer = Self.makeBoom(format: format)
        rollBuffer = Self.makeRoll(format: format)
        strafeBuffer = Self.makeStrafe(format: format)
        whistleBuffer = Self.makeWhistle(format: format)
        ricochetBuffer = Self.makeRicochet(format: format)
        humBuffer = Self.makeHum(format: format)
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

        guard format.sampleRate == 44_100, format.channelCount == 1 else {
            started = false
            return
        }

        let engine = AVAudioEngine()
        let mixer = engine.mainMixerNode
        var players: [AVAudioPlayerNode] = []
        for _ in 0..<4 {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: mixer, format: format)
            players.append(node)
        }
        let drone = AVAudioPlayerNode()
        engine.attach(drone)
        engine.connect(drone, to: mixer, format: format)

        do {
            try engine.start()
        } catch {
            started = false
            return
        }

        self.engine = engine
        self.mixer = mixer
        self.players = players
        self.dronePlayer = drone
        mixer.outputVolume = enabled ? 0.92 : 0
        started = true
        players.forEach { $0.play() }
        drone.play()
        updateDroneHum()
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        mixer?.outputVolume = on ? 0.92 : 0
        updateDroneHum()
    }

    func stop() {
        players.forEach { $0.stop() }
        dronePlayer?.stop()
        engine?.stop()
        engine = nil
        mixer = nil
        players = []
        dronePlayer = nil
        started = false
    }

    func play(_ cue: Cue) {
        guard enabled, started, !players.isEmpty else { return }
        let buffer: AVAudioPCMBuffer?
        switch cue {
        case .rifle: buffer = rifleBuffer
        case .burst: buffer = burstBuffer
        case .explosion: buffer = explosionBuffer
        case .boom: buffer = boomBuffer
        case .roll: buffer = rollBuffer
        case .strafe: buffer = strafeBuffer
        case .whistle: buffer = whistleBuffer
        case .ricochet: buffer = ricochetBuffer
        }
        guard let buffer else { return }
        let node = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        if !node.isPlaying { node.play() }
    }

    func setDroneActive(_ active: Bool) {
        guard started else { return }
        if active && enabled {
            updateDroneHum()
        } else {
            dronePlayer?.stop()
            dronePlayer?.play()
        }
    }

    static func smokeTestBuffers() -> Bool {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return false }
        let buffers = [
            makeRifle(format: format),
            makeBurst(format: format),
            makeExplosion(format: format),
            makeBoom(format: format),
            makeRoll(format: format),
            makeStrafe(format: format),
            makeWhistle(format: format),
            makeRicochet(format: format),
            makeHum(format: format)
        ]
        let loaded = buffers.allSatisfy { buffer in
            guard let buffer else { return false }
            return buffer.frameLength > 0 && buffer.floatChannelData != nil
        }
        guard loaded, let explosion = makeExplosion(format: format), let stats = measure(explosion) else { return false }
        if !(stats.meanDB >= -15.5 && stats.meanDB <= -11.5 && stats.peakDB >= -1.2 && stats.peakDB <= -0.2) {
            print(String(format: "explosion loudness mean %.2f peak %.2f", stats.meanDB, stats.peakDB))
            return false
        }
        return true
    }

    static func measure(_ buffer: AVAudioPCMBuffer) -> (meanDB: Float, peakDB: Float)? {
        guard let data = buffer.floatChannelData?[0] else { return nil }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return nil }
        var sum: Float = 0
        var peak: Float = 0
        for i in 0..<count {
            let sample = data[i]
            sum += sample * sample
            peak = max(peak, abs(sample))
        }
        let rms = sqrt(sum / Float(count))
        return (20 * log10(max(rms, 0.000_000_1)), 20 * log10(max(peak, 0.000_000_1)))
    }

    private func updateDroneHum() {
        guard let dronePlayer, let humBuffer else { return }
        dronePlayer.stop()
        dronePlayer.play()
        if enabled {
            dronePlayer.scheduleBuffer(humBuffer, at: nil, options: [.loops], completionHandler: nil)
            dronePlayer.volume = 0.18
        }
    }

    private static func makeRifle(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        normalize(makeBuffer(format: format, duration: 0.11) { t, _ in
            let env = exp(-t * 34)
            let click = sin(2 * .pi * 1950 * t) * exp(-t * 80)
            let noise = Float.random(in: -1...1) * 0.62
            let body = sin(2 * .pi * 180 * t) * 0.32
            return (noise + click * 0.8 + body) * env
        }, targetMeanDB: -13.5)
    }

    private static func makeBurst(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        normalize(makeBuffer(format: format, duration: 0.28) { t, _ in
            let shotIndex = Int(t / 0.07)
            let local = t - Float(shotIndex) * 0.07
            guard shotIndex < 4 else { return 0 }
            let env = exp(-local * 42)
            let noise = Float.random(in: -1...1) * 0.5
            let tone = sin(2 * .pi * 1400 * local) * 0.28
            return (noise + tone) * env
        }, targetMeanDB: -13.5)
    }

    private static func makeExplosion(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        normalize(makeBuffer(format: format, duration: 0.85) { t, _ in
            let crack = Float.random(in: -1...1) * exp(-t * 28) * 0.42
            let sub = sin(2 * .pi * (42 - t * 18) * t) * exp(-t * 3.6) * 0.72
            let body = sin(2 * .pi * 78 * t) * exp(-t * 5.2) * 0.38
            let debris = Float.random(in: -1...1) * exp(-max(t - 0.08, 0) * 2.8) * (t > 0.06 ? 0.22 : 0)
            return crack + sub + body + debris
        })
    }

    private static func makeBoom(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        normalize(makeBuffer(format: format, duration: 1.05) { t, _ in
            let crack = Float.random(in: -1...1) * exp(-t * 36) * 0.8
            let sub = sin(2 * .pi * (36 - t * 12) * t) * exp(-t * 3.4) * 0.95
            let debris = Float.random(in: -1...1) * exp(-max(t - 0.12, 0) * 2.6) * (t > 0.08 ? 0.32 : 0)
            return crack + sub + debris
        })
    }

    private static func makeWhistle(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        normalize(makeBuffer(format: format, duration: 0.42) { t, _ in
            let freq = 1400 - t * 1800
            let env = sin(min(t / 0.42, 1) * .pi)
            return sin(2 * .pi * freq * t) * env * 0.35
        }, targetMeanDB: -16)
    }

    private static func makeRicochet(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        normalize(makeBuffer(format: format, duration: 0.12) { t, _ in
            let ping = sin(2 * .pi * (2400 - t * 9000) * t) * exp(-t * 28)
            let grit = Float.random(in: -1...1) * exp(-t * 40) * 0.35
            return ping * 0.7 + grit
        }, targetMeanDB: -14)
    }

    private static func makeRoll(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        makeBuffer(format: format, duration: 0.42) { t, _ in
            let env = sin(min(t / 0.42, 1) * .pi)
            let rpm = 140 + t * 220
            let whir = sin(2 * .pi * rpm * t) * 0.28
            let noise = Float.random(in: -1...1) * 0.12
            return (whir + noise) * env * 0.55
        }
    }

    private static func makeStrafe(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        makeBuffer(format: format, duration: 0.46) { t, _ in
            let shot = Int(t / 0.045)
            let local = t - Float(shot) * 0.045
            guard shot < 10 else { return 0 }
            let env = exp(-local * 50)
            let noise = Float.random(in: -1...1) * 0.5
            let tone = sin(2 * .pi * 980 * local) * 0.22
            return (noise + tone) * env * 0.42
        }
    }

    private static func makeHum(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        makeBuffer(format: format, duration: 0.6) { t, _ in
            let a = sin(2 * .pi * 92 * t) * 0.22
            let b = sin(2 * .pi * 184 * t) * 0.08
            let c = sin(2 * .pi * 46 * t) * 0.12
            return a + b + c
        }
    }

    private static func makeBuffer(
        format: AVAudioFormat,
        duration: Float,
        sample: (Float, Int) -> Float
    ) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(duration * Float(format.sampleRate))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        guard let data = buffer.floatChannelData?[0] else { return nil }
        for i in 0..<Int(frames) {
            let t = Float(i) / Float(format.sampleRate)
            data[i] = max(-1, min(1, sample(t, i)))
        }
        return buffer
    }

    private static func normalize(_ buffer: AVAudioPCMBuffer?, targetMeanDB: Float = -13.5, peakDB: Float = -0.5) -> AVAudioPCMBuffer? {
        guard let buffer, let data = buffer.floatChannelData?[0] else { return buffer }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return buffer }
        var sum: Float = 0
        var peak: Float = 0
        for i in 0..<count {
            sum += data[i] * data[i]
            peak = max(peak, abs(data[i]))
        }
        let rms = sqrt(sum / Float(count))
        let targetRMS = pow(10, targetMeanDB / 20)
        let peakLimit = pow(10, peakDB / 20)
        var gain = rms > 0.000_000_1 ? targetRMS / rms : 1
        if peak * gain > peakLimit {
            gain = peakLimit / max(peak, 0.000_000_1)
        }
        for i in 0..<count {
            data[i] = max(-peakLimit, min(peakLimit, data[i] * gain))
        }
        return buffer
    }
}
