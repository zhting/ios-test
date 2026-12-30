import SwiftUI
import UIKit

/// Simulator stand-in for the 360° green-screen scene. Frames decode only after
/// this scene opens, matching the real-device lazy path.
struct SimulatorWoman360PreviewView: View {
    let onSwitchScene: () -> Void

    @StateObject private var cache = SimulatorWoman360Store()
    @State private var isLocked = false
    @State private var viewMode: Woman360ViewMode = .orbit
    @State private var reverseDirection = false
    @State private var displayedAngle = 0
    @State private var autoAngle: Float = 0

    var body: some View {
        ZStack {
            mockTabletop
                .ignoresSafeArea()
            Woman360HUDView(
                statusText: statusText,
                isLocked: isLocked,
                canLock: true,
                angleDegrees: displayedAngle,
                loadedFrameCount: cache.loadedCount,
                framesReady: cache.framesReady,
                modeTitle: viewMode.hudTitle,
                reverseDirection: reverseDirection,
                onLock: {
                    isLocked = true
                    displayedAngle = 0
                    autoAngle = 0
                },
                onRelock: {
                    isLocked = false
                    displayedAngle = 0
                    autoAngle = 0
                },
                onToggleMode: { viewMode.toggle() },
                onToggleDirection: { reverseDirection.toggle() },
                onResetHeading: {
                    displayedAngle = 0
                    autoAngle = 0
                },
                onSwitchScene: onSwitchScene
            )
        }
        .statusBarHidden(true)
        .task {
            await cache.loadIfNeeded()
        }
        .onDisappear {
            cache.release()
        }
        .onReceive(Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()) { _ in
            guard isLocked, viewMode == .auto, cache.framesReady else { return }
            autoAngle = Woman360ChromaKey.wrapDegrees(autoAngle + 36 / 30)
            let directed = reverseDirection ? Woman360ChromaKey.wrapDegrees(360 - autoAngle) : autoAngle
            displayedAngle = Int(directed.rounded()) % 360
        }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard isLocked, viewMode == .orbit, cache.framesReady else { return }
                    let delta = Float(value.translation.width / 3.2)
                    let raw = Woman360ChromaKey.wrapDegrees(delta)
                    let directed = reverseDirection ? Woman360ChromaKey.wrapDegrees(360 - raw) : raw
                    displayedAngle = Int(directed.rounded()) % 360
                }
        )
    }

    private var statusText: String {
        if cache.framesFailed {
            return "360°视频加载失败"
        }
        if !cache.framesReady {
            return "正在准备360°视角..."
        }
        if isLocked {
            return viewMode == .orbit ? "左右拖动查看全身" : "自动环绕播放中"
        }
        return "对准桌面点击固定平面"
    }

    private var mockTabletop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.18, green: 0.12, blue: 0.14),
                    Color(red: 0.30, green: 0.18, blue: 0.20)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 14) {
                Spacer()
                Text("模拟器预览")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                Text("360°真人需在 iPhone 13 Pro 等真机放入桌面")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                Text(cache.loadSummary)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(cache.framesReady ? Color.green.opacity(0.9) : Color.orange.opacity(0.9))

                if cache.loadedCount > 0, let image = cache.preview(for: displayedAngle) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 280)
                        .padding(.top, 4)
                } else if !isLocked {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.55), lineWidth: 2)
                        .frame(width: 54, height: 54)
                        .overlay(
                            Circle()
                                .strokeBorder(Color(red: 0.86, green: 0.38, blue: 0.48).opacity(0.85), lineWidth: 1)
                                .frame(width: 18, height: 18)
                        )
                        .padding(.top, 12)
                }
                Spacer()
                Spacer()
            }
        }
    }
}

@MainActor
final class SimulatorWoman360Store: ObservableObject {
    @Published var framesReady = false
    @Published var framesFailed = false
    @Published var loadedCount = 0
    @Published var loadSummary = "正在准备360°视角..."
    private let cache = Woman360FrameCache()
    private var images: [UIImage] = []

    func loadIfNeeded() async {
        guard !framesReady else { return }
        loadSummary = "正在准备360°视角..."
        do {
            try await cache.load { [weak self] count in
                self?.loadedCount = count
                self?.images = self?.cache.previewImages ?? []
                self?.loadSummary = "加载中 \(count)/60"
            }
            images = cache.previewImages
            framesReady = cache.isReady && images.count == Woman360FrameCache.frameCount
            framesFailed = !framesReady
            loadedCount = cache.loadedCount
            loadSummary = framesReady ? "已就绪 60/60" : "360°视频加载失败"
        } catch {
            framesFailed = true
            framesReady = false
            loadSummary = "360°视频加载失败"
        }
    }

    func preview(for angle: Int) -> UIImage? {
        let source = images.isEmpty ? cache.previewImages : images
        guard !source.isEmpty else { return nil }
        let mapped = Woman360ChromaKey.frameIndex(forDegrees: Float(angle), frameCount: Woman360FrameCache.frameCount)
        return source[min(mapped, source.count - 1)]
    }

    func release() {
        images.removeAll()
        cache.release()
        framesReady = false
    }
}
