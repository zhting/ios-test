# 晨铃

一个用来验证本机 iOS 开发环境的简易闹钟 App。界面用 SwiftUI 编写，支持添加、开关、重复、贪睡和本地通知。

## 环境要求

- macOS + Xcode 27.2（本仓库默认）
- iOS 18.0 及以上模拟器
- 可选：`xcodegen`（工程已生成 `ChenLing.xcodeproj`，日常构建不必再跑）

## 启动 iOS 模拟器

Xcode 27 使用 Device Hub，而不是旧的 Simulator.app。

```bash
# 查看可用设备
xcrun simctl list devices available

# 启动 iPhone 18 Pro（iOS 27.2）
xcrun simctl boot 9C97C980-DAD3-41AB-B4DE-0B8E5A081795
open /Applications/Xcode-27.2.app/Contents/Applications/DeviceHub.app
```

把 UDID 换成 `xcrun simctl list devices available` 里你要用的那台设备即可。

## 编译并安装到模拟器

```bash
xcodebuild \
  -project ChenLing.xcodeproj \
  -scheme ChenLing \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2' \
  -derivedDataPath DerivedData \
  build

xcrun simctl install booted DerivedData/Build/Products/Debug-iphonesimulator/ChenLing.app
xcrun simctl launch booted com.zhting.chenling
```

如果改了 `project.yml`，先重新生成工程：

```bash
xcodegen generate
```

## 功能

- 实时时钟与下一个闹钟倒计时
- 添加 / 编辑 / 删除闹钟
- 开关、重复（仅一次、工作日、每天或自选星期）
- 到点全屏响铃，可关闭或再睡 5 分钟
- 本地通知提醒
