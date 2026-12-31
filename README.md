# 灵光提词器（LuminaPrompter）— iOS 原生悬浮画中画提词器

一款专为 iPhone 打造的原生 SwiftUI + AVKit 提词器应用（支持 **iOS 16.0+**），采用系统级 `AVPictureInPictureController` + `AVSampleBufferDisplayLayer` 架构，支持将滚动台词以**画中画悬浮窗**形式固定在 iPhone 系统相机、抖音、小红书、剪映、微信视频号等任意 App 之上，同时内置摄像头提词录制、实时语音智能跟随和蓝牙遥控能力。

---

## 核心特性

### 1. 系统级画中画悬浮模式（PiP）
- **真·系统级悬浮**：基于 `AVSampleBufferDisplayLayer` + CoreText 高性能离屏预排版渲染 + `CVPixelBufferPool`，后台采用 `DispatchSourceTimer` 稳定输出 30fps（彻底避免 `CADisplayLink` 进后台冻结的问题）。
- **悬浮窗内直接控词**：实现 `AVPictureInPictureSampleBufferPlaybackDelegate`，在系统相机或抖音界面无需切回 App，轻点悬浮窗即可使用原生 **播放 / 暂停** 与 **±快退 / 快进** 按钮。
- **不抢占拍摄录音**：`AudioSessionCoordinator` 在画中画模式下配置 `.playback` + `.mixWithOthers`，避免打断系统相机与第三方拍摄软件的麦克风收音。
- **多种画幅比例与自动弹出**：支持 `16:7 窄条`、`16:9 横屏`、`4:3 紧凑`、`3:4 竖版` 动态切换，支持设置「返回桌面 / 切换应用时自动弹出画中画」。

### 2. 文稿库与导入导出
- 多篇文稿本地持久化存储（Application Support JSON），支持分类筛选、置顶、搜索、复制与系统分享导出。
- 支持 **剪贴板一键导入** 及 **TXT / Markdown 文件导入**（自动兼容 UTF-8 / UTF-16 / GB18030 中文编码）。
- 实时统计有效朗读字数（中文字 + 英文词）及自然口播预计时长，内置「口播智能分段」排版工具。

### 3. 提词视觉与物理分光镜适配
- 滚动速度（`0.3x ~ 3.5x`）、字号、行距、左右边距、背景不透明度、5 套演播级主题配色。
- 可调节位置的 **阅读焦点参考线与高亮带**（默认位于顶部三分之一处，贴近前置镜头减少视线偏移）。
- **水平镜像 / 垂直翻转**（适配专业分光镜提词器硬件）、开拍前 `0 / 3 / 5 / 10 秒` 倒计时、屏幕常亮。

### 4. 内置摄像头提词录制
- 全屏相机实时预览，顶部紧贴前置镜头与灵动岛区域渲染半透明悬浮提词窗，支持**底部拖拽实时调整提词框高度与透明度**。
- 支持前后镜头切换、1080P / 4K 分辨率切换、后置闪光灯补光，开拍倒计时与台词滚动同步联动，录制完成一键保存至 iPhone 系统相册。

### 5. 语音智能跟随与蓝牙遥控
- **语音跟随**：基于 Apple `Speech` 框架与前向滑动窗口模糊匹配算法，支持中文普通话、繁體中文及英文，自动处理 60 秒单次识别上限无缝续接，语速快慢与停顿自动跟读。
- **蓝牙自拍杆 / 音量键触发**：可选开启音量键拦截（配合隐形 `MPVolumeView` 自动复位音量避免触发上限），自定义触发动作（播放暂停 / 回退 3 秒 / 循环切速）。
- **蓝牙耳机媒体键 & 外接键盘 / 翻页笔**：支持 `MPRemoteCommandCenter` 与 `UIKeyCommand`（空格播停、↑↓ 调速、←→ 回退前进、R 回顶、P 切画中画）。

---

## 项目目录结构

```text
LuminaPrompter/
├── project.yml                                # XcodeGen 配置文件
├── LuminaPrompter.xcodeproj/                  # 原生 Xcode 工程（Mac 可直接打开）
├── .github/workflows/build-ios-ipa.yml        # 无 Mac 云端构建未签名 .ipa 工作流
└── LuminaPrompter/
    ├── App/LuminaPrompterApp.swift            # 应用入口与生命周期协调
    ├── Models/
    │   ├── PrompterScript.swift               # 文稿模型与口播时长估算
    │   └── PrompterSettings.swift             # 提词/画中画/语音/遥控设置模型
    ├── Stores/ScriptStore.swift               # 文稿持久化与编码自适应导入
    ├── Services/
    │   ├── AudioSessionCoordinator.swift      # AVAudioSession 场景切换与中断恢复
    │   ├── PiPFrameRenderer.swift             # CoreText + CVPixelBufferPool 离屏帧渲染
    │   ├── PiPTeleprompterEngine.swift        # AVKit 画中画播放与后台驱动引擎
    │   ├── SpeechFollowService.swift          # SFSpeechRecognizer 语音模糊跟读引擎
    │   ├── CameraRecorderService.swift        # AVCaptureSession 录制与相册保存
    │   └── RemoteControlService.swift         # 自拍杆音量键 / 媒体键 / 外接键盘遥控
    ├── Views/
    │   ├── MainTabView.swift                  # 主标签导航与持久 PiP 宿主层
    │   ├── Scripts/                           # 文稿库与编辑器
    │   ├── Prompter/                          # 全屏提词台、画中画宿主层与快捷设置
    │   ├── Camera/                            # 内置摄像头提词录制页
    │   └── Settings/                          # 全局设置与画中画跨 App 教程
    └── Resources/
        ├── Info.plist                         # 权限声明与 UIBackgroundModes=[audio]
        └── Assets.xcassets/                   # 1024px 应用图标与主题配色
```

---

## 如何编译并安装到 iPhone

### 方式一：没有 Mac（Windows 电脑 + GitHub Actions 云端打包，推荐）

本项目已内置 [build-ios-ipa.yml](.github/workflows/build-ios-ipa.yml)，可直接利用 GitHub 免费提供的 `macos-15` 云端构建环境编译出 iPhone 安装包：

1. 将本文件夹推送到一个新的 GitHub 仓库（公开或私有均可）。
2. 打开仓库的 **Actions** 页面，选择 **Build iOS Unsigned IPA**，点击 **Run workflow**（也可在推送到 `main` 分支时自动触发）。
3. 等待约 2~4 分钟构建完成，在当次运行的 **Artifacts** 区域下载 `LuminaPrompter-iOS-Unsigned-IPA` 并解压得到 `LuminaPrompter-unsigned.ipa`。
4. 在 Windows 电脑上使用以下任一工具，通过免费 Apple ID 自签安装到你的 iPhone：
   - **Sideloadly**（最简单，USB 连接 iPhone，拖入 `.ipa` 输入 Apple ID 即可安装）
   - **AltStore / SideStore**（支持 Wi-Fi 自动续签）
   - **TrollStore**（若设备系统版本支持巨魔商店，可直接永久安装免 7 天续签）
5. 安装后在 iPhone 打开：**设置 > 通用 > VPN 与设备管理**，信任开发者证书即可启动。

### 方式二：使用 Mac + Xcode 直接真机运行

1. 在 Mac 上双击打开 `LuminaPrompter.xcodeproj`（或运行 `brew install xcodegen && xcodegen generate` 从 `project.yml` 重新生成工程）。
2. 选中 `LuminaPrompter` Target，进入 **Signing & Capabilities**：
   - 在 **Team** 下拉框选择你的 Apple ID（个人免费账号即可真机调试）。
   - 将 **Bundle Identifier** 改为你唯一的标识（例如 `com.yourname.luminaprompter`）。
   - 确认 **Background Modes** 中已勾选 **Audio, AirPlay, and Picture in Picture**（已在 `Info.plist` 中预置 `UIBackgroundModes = [audio]`）。
3. USB 连接 iPhone 真机，点击 Xcode 左上角 **Run (⌘R)** 即可安装运行。

---

## 真机画中画使用注意事项

1. **必须使用 iPhone 真机测试画中画**：iOS 模拟器不支持基于自定义 `AVSampleBufferDisplayLayer` 的画中画悬浮窗；摄像头录制同样需真机。
2. **确认系统开关已打开**：前往 iPhone **设置 > 通用 > 画中画**，确保 **自动开启画中画** 已打开。
3. **配合系统相机 / 抖音使用最佳实践**：
   - 在「提词悬浮」页点右上角 **画中画** 按钮（或直接上滑切换应用触发自动画中画）。
   - 打开原生相机或抖音后，将画中画悬浮窗拖动到屏幕顶部前置镜头正下方，可双指缩放大小。
   - 录制时可直接点悬浮窗里的 **播放 / 暂停 / 快退 / 快进** 控件，完全不影响镜头正常收音。
