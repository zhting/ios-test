import AVFoundation
import CryptoKit
import Foundation

struct SlapPainClip: Equatable {
    var name: String
    var heavy: Bool
}

enum SlapPainVoice {
    static let clips: [SlapPainClip] = [
        SlapPainClip(name: "pain_eh", heavy: false),
        SlapPainClip(name: "pain_si", heavy: false),
        SlapPainClip(name: "pain_wu", heavy: false),
        SlapPainClip(name: "pain_en", heavy: false),
        SlapPainClip(name: "pain_ah", heavy: true),
        SlapPainClip(name: "pain_aiyo", heavy: true),
        SlapPainClip(name: "pain_oh", heavy: true),
        SlapPainClip(name: "pain_tong", heavy: true)
    ]

    static func bundledURL(named name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "wav")
    }

    static let expectedByteSizes: [String: Int] = [
        "pain_ah": 85596,
        "pain_aiyo": 78092,
        "pain_eh": 76974,
        "pain_en": 66476,
        "pain_oh": 53858,
        "pain_si": 59372,
        "pain_tong": 92360,
        "pain_wu": 66018
    ]

    static let expectedSHA256: [String: String] = [
        "pain_ah": "48cda971f5ffb4f18b9832fef75fa38e464c86b3030d5361baf38e6fa6857df2",
        "pain_aiyo": "304f3d8aaf4e779154fa70c5167b11479ef0b833dfee97708bdcfed43ac04534",
        "pain_eh": "a6848d55201f0a8d1555017ebe8a9a3065f44f6e2b37809243d3bfa404c0e213",
        "pain_en": "d8342add9d2df120d29fe9a02aee441567ce10e87d3dd9c1a8c7d9196545e412",
        "pain_oh": "275fa83d99ac74477d740b50eb031cb2d346ab47d7b4da7a57a1a8770fbc6a44",
        "pain_si": "cc58b673cff11444c08dcfb93f2788a1f48eee0370c9907b0de74b3f891fc19d",
        "pain_tong": "63a7fddb8ed5e07aaa24e20e2049af457c34b9014d7b0f4a51f07164fc64afee",
        "pain_wu": "3340020bb7f2db272ada6a496a455258954462fee5d2a675d903905c4792de84"
    ]

    static func allClipsLoad() -> Bool {
        clips.allSatisfy { clip in
            guard let url = bundledURL(named: clip.name) else { return false }
            return (try? AVAudioFile(forReading: url)) != nil
        }
    }

    static func bundledClipsMatchHumanRecordings() -> Bool {
        clips.allSatisfy { clip in
            guard let url = bundledURL(named: clip.name),
                  let expectedSize = expectedByteSizes[clip.name],
                  let expectedHash = expectedSHA256[clip.name],
                  let data = try? Data(contentsOf: url),
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int else {
                return false
            }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return size == expectedSize && digest == expectedHash
        }
    }

    static func loudnessPasses() -> Bool {
        let urls = clips.compactMap { bundledURL(named: $0.name) } + [Bundle.main.url(forResource: "slap_palm", withExtension: "wav")].compactMap { $0 }
        guard urls.count == clips.count + 1 else { return false }
        return urls.allSatisfy { url in
            guard let stats = measure(url: url) else { return false }
            return stats.maxDB >= -2.0 && stats.meanDB >= -16.0
        }
    }

    static func measure(url: URL) -> (meanDB: Float, maxDB: Float)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
            return nil
        }
        do {
            try file.read(into: buffer)
        } catch {
            return nil
        }
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        var sum: Float = 0
        var peak: Float = 0
        let count = Int(buffer.frameLength)
        guard count > 0 else { return nil }
        for i in 0..<count {
            let sample = channel[i]
            sum += sample * sample
            peak = max(peak, abs(sample))
        }
        let rms = sqrt(sum / Float(count))
        let meanDB = 20 * log10(max(rms, 0.000_000_1))
        let maxDB = 20 * log10(max(peak, 0.000_000_1))
        return (meanDB, maxDB)
    }
}

struct SlapPainPicker {
    private var lastName: String?
    private var lightCursor = 0
    private var heavyCursor = 0

    mutating func reset() {
        lastName = nil
        lightCursor = 0
        heavyCursor = 0
    }

    mutating func next(force: SlapForceTier) -> SlapPainClip {
        let pool = SlapPainVoice.clips.filter { force == .light ? !$0.heavy : $0.heavy || force == .medium }
        let usable = pool.isEmpty ? SlapPainVoice.clips : pool
        var index = force == .light ? lightCursor : heavyCursor
        var chosen = usable[index % usable.count]
        if chosen.name == lastName, usable.count > 1 {
            index += 1
            chosen = usable[index % usable.count]
        }
        if force == .light {
            lightCursor = index + 1
        } else {
            heavyCursor = index + 1
        }
        lastName = chosen.name
        return chosen
    }
}
