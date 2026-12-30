import Foundation
import SwiftUI

@main
struct TabletopBattleARApp: App {
    init() {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-smoke-test") {
            let report = MainActor.assumeIsolated { ProceduralSmokeTest.run() }
            print(report.summary)
            for line in report.details {
                print(line)
            }
            fflush(stdout)
            if ProcessInfo.processInfo.arguments.contains("-exit-after-smoke-test") {
                exit(report.passed ? 0 : 1)
            }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
