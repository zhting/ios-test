import SwiftUI
import UIKit

struct SimulatorTryOnPreviewView: View {
    let onSwitchScene: () -> Void
    @State private var outfit: TryOnOutfit = .suit
    @State private var showOriginal = false
    @State private var usingFrontCamera = false
    @State private var fitScale: CGFloat = 1
    @State private var preview: UIImage?
    @State private var status = "模拟器无摄像头，正在生成换装预览…"

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.12, green: 0.13, blue: 0.16), Color(red: 0.20, green: 0.16, blue: 0.14)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            if let preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 28)
                    .padding(.vertical, 120)
            }
            TryOnHUDView(
                statusText: status,
                usingFrontCamera: usingFrontCamera,
                showOriginal: showOriginal,
                outfit: outfit,
                fitScale: fitScale,
                onBack: onSwitchScene,
                onToggleCamera: { usingFrontCamera.toggle() },
                onToggleOriginal: {
                    showOriginal.toggle()
                    renderPreview()
                },
                onSelectOutfit: {
                    outfit = $0
                    showOriginal = false
                    renderPreview()
                },
                onFitScale: {
                    fitScale = $0
                    renderPreview()
                }
            )
        }
        .statusBarHidden(true)
        .onAppear {
            let report = TryOnSelfCheck.run()
            status = report.passed ? "已锁定人物 · 换装中" : "换装自检未通过"
            renderPreview()
        }
        .onDisappear {
            preview = nil
            TryOnOutfitFactory.releaseCache()
        }
    }

    private func renderPreview() {
        let image = TryOnSelfCheck.makePreviewImage(outfit: outfit, showOriginal: showOriginal, fitScale: fitScale)
        preview = image.map { UIImage(cgImage: $0) }
    }
}
