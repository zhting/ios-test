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
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
