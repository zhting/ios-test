import SwiftUI
import UIKit

struct ContentView: View {
    @State private var tapCount = 0
    @State private var themeIndex = 0

    private let themes: [(name: String, color: Color)] = [
        ("天蓝", .blue),
        ("翠绿", .green),
        ("珊瑚", .orange),
        ("靛紫", .indigo)
    ]

    private var accent: Color {
        themes[themeIndex].color
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var bundleID: String {
        Bundle.main.bundleIdentifier ?? "Unknown"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    statusHeader
                    interactiveCard
                    themePickerCard
                    deviceInfoCard
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("iOS Sideload 测试")
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(accent)
    }

    private var statusHeader: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(accent)

            Text("部署运行成功！")
                .font(.title2.bold())

            Text("这个原生 SwiftUI 应用由 GitHub Actions 云端编译，并通过 Sideloadly 安装到你的真机。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var interactiveCard: some View {
        VStack(spacing: 16) {
            Text("交互与触感测试")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("\(tapCount)")
                .font(.system(size: 52, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
                .contentTransition(.numericText())

            HStack(spacing: 12) {
                Button {
                    triggerHaptic(.medium)
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        tapCount += 1
                    }
                } label: {
                    Label("点我 +1", systemImage: "hand.tap.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    triggerHaptic(.light)
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        tapCount = 0
                    }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.headline)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 16)
                }
                .buttonStyle(.bordered)
                .disabled(tapCount == 0)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var themePickerCard: some View {
        VStack(spacing: 12) {
            Text("主题色切换")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                ForEach(Array(themes.enumerated()), id: \.offset) { index, theme in
                    Button {
                        triggerHaptic(.light)
                        withAnimation(.easeInOut(duration: 0.2)) {
                            themeIndex = index
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(theme.color)
                                .frame(width: 12, height: 12)
                            Text(theme.name)
                                .font(.subheadline.weight(.medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(themeIndex == index ? theme.color.opacity(0.18) : Color(.tertiarySystemGroupedBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(themeIndex == index ? theme.color : .clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var deviceInfoCard: some View {
        VStack(spacing: 10) {
            Text("真机环境信息")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 2)

            infoRow(label: "系统", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
            Divider()
            infoRow(label: "设备类型", value: UIDevice.current.model)
            Divider()
            infoRow(label: "应用版本", value: appVersion)
            Divider()
            infoRow(label: "Bundle ID", value: bundleID)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.monospaced())
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func triggerHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
