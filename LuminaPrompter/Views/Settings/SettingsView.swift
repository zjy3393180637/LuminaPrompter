import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var scriptStore: ScriptStore
    @EnvironmentObject private var pipEngine: PiPTeleprompterEngine
    @State private var showResetAlert: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("画中画悬浮核心配置") {
                    HStack {
                        Text("设备画中画支持状态")
                        Spacer()
                        Label(
                            pipEngine.isPiPSupported ? "已支持" : "模拟器/未开启",
                            systemImage: pipEngine.isPiPSupported ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pipEngine.isPiPSupported ? .green : .orange)
                    }

                    Picker("默认悬浮窗画幅", selection: $scriptStore.settings.pipAspectPreset) {
                        ForEach(PiPAspectPreset.allCases) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }

                    Toggle("返回桌面 / 切相机自动弹出画中画", isOn: $scriptStore.settings.autoStartPiPOnBackground)

                    Toggle("提词期间保持屏幕常亮", isOn: $scriptStore.settings.keepScreenAwake)
                }

                Section("语音智能跟随") {
                    Picker("口播识别语言", selection: $scriptStore.settings.speechLanguage) {
                        ForEach(SpeechLanguageOption.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("跟读平滑灵敏度")
                            Spacer()
                            Text("\(Int(scriptStore.settings.voiceFollowSensitivity * 100))%")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $scriptStore.settings.voiceFollowSensitivity, in: 0.3...1.0, step: 0.05)
                    }
                }

                Section("蓝牙自拍杆与外接键盘遥控") {
                    Toggle("启用蓝牙自拍杆 / 音量键触发", isOn: $scriptStore.settings.volumeButtonRemoteEnabled)

                    if scriptStore.settings.volumeButtonRemoteEnabled {
                        Picker("按键触发动作", selection: $scriptStore.settings.volumeButtonAction) {
                            ForEach(RemoteTriggerAction.allCases) { action in
                                Text(action.rawValue).tag(action)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("外接蓝牙键盘 / 翻页笔快捷键")
                            .font(.subheadline.weight(.medium))
                        Group {
                            Text("• 空格 / 回车：开始或暂停滚动")
                            Text("• 方向键 ↑ / ↓：加快或减慢滚动速度")
                            Text("• 方向键 ← / → 或翻页键：回退或前进")
                            Text("• R 键：一键回到文稿顶部")
                            Text("• P 键：一键开启或关闭画中画")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("配合 iPhone 原生相机 / 抖音画中画教程") {
                    tutorialRow(
                        step: "1",
                        title: "开启系统画中画权限",
                        detail: "确认 iPhone「设置 > 通用 > 画中画 > 自动开启画中画」已打开。"
                    )
                    tutorialRow(
                        step: "2",
                        title: "启动谨言画中画悬浮窗",
                        detail: "在「提词悬浮」页点击右上角「开启画中画」，或开启自动画中画后直接上滑回桌面。"
                    )
                    tutorialRow(
                        step: "3",
                        title: "打开相机并贴近前置镜头",
                        detail: "打开系统相机、抖音、小红书或剪映；把画中画窗口拖到屏幕最顶部前置镜头正下方，可双指缩放悬浮窗大小。"
                    )
                    tutorialRow(
                        step: "4",
                        title: "悬浮窗内直接控词",
                        detail: "轻点悬浮窗即可使用原生「播放/暂停」及「快退/快进」按钮，无需切回 App，且不干扰相机正常收音录像。"
                    )
                }

                Section {
                    Button(role: .destructive) {
                        showResetAlert = true
                    } label: {
                        Text("恢复全部默认设置")
                    }
                }
            }
            .navigationTitle("设置与指南")
            .alert("恢复默认设置", isPresented: $showResetAlert) {
                Button("取消", role: .cancel) {}
                Button("确认重置", role: .destructive) {
                    scriptStore.resetSettings()
                }
            } message: {
                Text("这会将提词速度、字号、画中画比例和遥控选项恢复为初始值，不会删除您的文稿。")
            }
        }
    }

    private func tutorialRow(step: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(step)
                .font(.caption.bold())
                .foregroundStyle(.black)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
