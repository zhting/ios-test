import SwiftUI

struct ContentView: View {
    @State private var scene: AppSceneKind = .home

    var body: some View {
        Group {
            switch scene {
            case .home:
                HomeSwitcherView(
                    onPickBattlefield: { scene = .battlefield },
                    onPickDancer: { scene = .dancer },
                    onPickSlap: { scene = .slap },
                    onPickWoman360: { scene = .woman360 },
                    onPickTryOn: { scene = .tryOn },
                    onPickHoloCast: { scene = .holoCast },
                    onPickFireworks: { scene = .fireworks }
                )
            case .battlefield:
                battlefieldScene
            case .dancer:
                dancerScene
            case .slap:
                slapScene
            case .woman360:
                woman360Scene
            case .tryOn:
                tryOnScene
            case .holoCast:
                holoCastScene
            case .fireworks:
                fireworksScene
            }
        }
    }

    @ViewBuilder
    private var battlefieldScene: some View {
        #if targetEnvironment(simulator)
        SimulatorPreviewView(onSwitchScene: { scene = .home })
        #else
        ARBattleScreen(onSwitchScene: { scene = .home })
        #endif
    }

    @ViewBuilder
    private var dancerScene: some View {
        #if targetEnvironment(simulator)
        SimulatorDancerPreviewView(onSwitchScene: { scene = .home })
        #else
        ARDancerScreen(onSwitchScene: { scene = .home })
        #endif
    }

    @ViewBuilder
    private var slapScene: some View {
        #if targetEnvironment(simulator)
        SimulatorSlapPreviewView(onSwitchScene: { scene = .home })
        #else
        ARSlapScreen(onSwitchScene: { scene = .home })
        #endif
    }

    @ViewBuilder
    private var woman360Scene: some View {
        #if targetEnvironment(simulator)
        SimulatorWoman360PreviewView(onSwitchScene: { scene = .home })
        #else
        ARWoman360Screen(onSwitchScene: { scene = .home })
        #endif
    }

    @ViewBuilder
    private var tryOnScene: some View {
        #if targetEnvironment(simulator)
        SimulatorTryOnPreviewView(onSwitchScene: { scene = .home })
        #else
        VirtualTryOnScreen(onSwitchScene: { scene = .home })
        #endif
    }

    @ViewBuilder
    private var holoCastScene: some View {
        #if targetEnvironment(simulator)
        SimulatorHoloPreviewView(onSwitchScene: { scene = .home })
        #else
        ARHoloScreen(onSwitchScene: { scene = .home })
        #endif
    }

    @ViewBuilder
    private var fireworksScene: some View {
        #if targetEnvironment(simulator)
        SimulatorFireworkPreviewView(onSwitchScene: { scene = .home })
        #else
        ARFireworkScreen(onSwitchScene: { scene = .home })
        #endif
    }
}

#Preview {
    ContentView()
}
