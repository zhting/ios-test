import AVFoundation
import AudioToolbox
import Foundation

final class AlarmRinger: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.zhting.chenling.ringer")
    private var player: AVAudioPlayer?
    private var fallbackTimer: DispatchSourceTimer?
    private var startID = UUID()

    func start() {
        queue.async { [self] in
            stopLocked()
            let currentStartID = UUID()
            startID = currentStartID
            activateSession {
                self.queue.async {
                    guard self.startID == currentStartID else { return }
                    self.playLoopingAlarmLocked()
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            stopLocked()
        }
    }

    private func stopLocked() {
        startID = UUID()
        player?.stop()
        player = nil
        fallbackTimer?.cancel()
        fallbackTimer = nil
    }

    private func playLoopingAlarmLocked() {
        if let url = Bundle.main.url(forResource: "alarm", withExtension: "wav"),
           let player = try? AVAudioPlayer(contentsOf: url) {
            player.numberOfLoops = -1
            player.volume = 1
            player.prepareToPlay()
            player.play()
            self.player = player
            return
        }

        AudioServicesPlaySystemSound(1005)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1.4, repeating: 1.4)
        timer.setEventHandler {
            AudioServicesPlaySystemSound(1005)
        }
        timer.resume()
        fallbackTimer = timer
    }

    private func activateSession(completion: @escaping @Sendable () -> Void) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers])

        if #available(iOS 27.0, *) {
            session.activate(options: []) { _, _ in
                completion()
            }
        } else {
            try? session.setActive(true)
            completion()
        }
    }
}
