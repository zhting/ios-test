import SwiftUI
import UIKit

struct VirtualTryOnScreen: View {
    let onSwitchScene: () -> Void
    @StateObject private var controller = TryOnController()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = controller.previewImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text(controller.cameraDenied ? "需要相机权限以进行人物换装" : "正在打开相机…")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            TryOnHUDView(
                statusText: controller.statusText,
                usingFrontCamera: controller.usingFrontCamera,
                showOriginal: controller.showOriginal,
                outfit: controller.outfit,
                fitScale: controller.fitScale,
                onBack: onSwitchScene,
                onToggleCamera: { controller.toggleCamera() },
                onToggleOriginal: { controller.toggleOriginal() },
                onSelectOutfit: { controller.selectOutfit($0) },
                onFitScale: { controller.updateFitScale($0) }
            )
        }
        .statusBarHidden(true)
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
    }
}

struct TryOnHUDView: View {
    let statusText: String
    let usingFrontCamera: Bool
    let showOriginal: Bool
    let outfit: TryOnOutfit
    let fitScale: CGFloat
    let onBack: () -> Void
    let onToggleCamera: () -> Void
    let onToggleOriginal: () -> Void
    let onSelectOutfit: (TryOnOutfit) -> Void
    let onFitScale: (CGFloat) -> Void

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.top, 10)
            Spacer()
            bottomBar
                .padding(.bottom, 18)
        }
        .padding(.horizontal, 14)
    }

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                hudButton("返回", action: onBack)
                Spacer(minLength: 0)
                Text(statusText)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.48), in: Capsule())
                Spacer(minLength: 0)
                hudButton(usingFrontCamera ? "切后摄" : "切自拍", emphasized: usingFrontCamera, action: onToggleCamera)
            }
            HStack {
                Spacer()
                hudButton(showOriginal ? "换装预览" : "原装对比", emphasized: showOriginal, action: onToggleOriginal)
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TryOnOutfit.allCases) { item in
                        Button {
                            onSelectOutfit(item)
                        } label: {
                            Text(item.title)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(item == outfit && !showOriginal ? Color.white.opacity(0.28) : Color.black.opacity(0.46), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 10) {
                Text("尺码微调")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Slider(
                    value: Binding(
                        get: { Double(fitScale) },
                        set: { onFitScale(CGFloat($0)) }
                    ),
                    in: 0.85...1.25
                )
                .tint(.white)
                Text(String(format: "%.2fx", fitScale))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func hudButton(_ title: String, emphasized: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(emphasized ? Color.white.opacity(0.28) : Color.black.opacity(0.48), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
