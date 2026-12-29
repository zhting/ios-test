# ios-test

最简 SwiftUI iOS 测试应用，通过 GitHub Actions (`macos-latest`) 自动编译无签名 `.ipa`，用于本地 **Sideloadly** 真机侧载测试。

## 项目结构

- `project.yml`：XcodeGen 工程配置（iOS 16.0+，无特殊特权 Entitlements）
- `Sources/IOSTestApp.swift`：SwiftUI 应用入口
- `Sources/ContentView.swift`：交互计数、触感反馈、主题切换与真机环境信息页
- `Sources/Assets.xcassets/`：App 图标与主题色资源
- `.github/workflows/build-ipa.yml`：云端 macOS 编译并发布 `.ipa` 到 GitHub Release

## 使用 Sideloadly 安装

1. 从 [Releases](https://github.com/zhting/ios-test/releases/latest) 下载 `IOSTest.ipa`。
2. 打开本地 **Sideloadly**，连接 iPhone，把 `IOSTest.ipa` 拖入窗口并输入你的 Apple ID 点击 **Start**。
3. 首次在 iPhone 上打开前，前往「设置 → 通用 → VPN 与设备管理」信任开发者证书（iOS 16+ 需同时开启「隐私与安全性 → 开发者模式」）。
