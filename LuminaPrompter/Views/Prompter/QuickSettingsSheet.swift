import SwiftUI

struct QuickSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var settings: PrompterSettings

    var body: some View {
        NavigationStack {
            Form {
                Section("画中画悬浮窗") {
                    Picker("画幅比例", selection: $settings.pipAspectPreset) {
                        ForEach(PiPAspectPreset.allCases) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("画中画字号倍率")
                            Spacer()
                            Text(String(format: "%.0f%%", settings.pipFontScale * 100))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.pipFontScale, in: 0.7...1.5, step: 0.05)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("画中画快进/回退步长")
                            Spacer()
                            Text(String(format: "%.1f 秒", settings.pipSkipSeconds))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.pipSkipSeconds, in: 1.5...10.0, step: 0.5)
                    }

                    Toggle("切换应用时自动弹出画中画", isOn: $settings.autoStartPiPOnBackground)
                }

                Section("排版与滚动") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("滚动速度")
                            Spacer()
                            Text("\(settings.speedMultiplierText) (\(Int(settings.scrollSpeed)) px/s)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.scrollSpeed, in: 16...180, step: 2)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("字体大小")
                            Spacer()
                            Text("\(Int(settings.fontSize)) pt")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.fontSize, in: 18...68, step: 1)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("行间距")
                            Spacer()
                            Text("\(Int(settings.lineSpacing)) pt")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.lineSpacing, in: 4...36, step: 2)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("左右安全边距")
                            Spacer()
                            Text("\(Int(settings.horizontalPadding)) pt")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.horizontalPadding, in: 10...64, step: 2)
                    }
                }

                Section("外观、主题与阅读参考线") {
                    Picker("配色主题", selection: $settings.theme) {
                        ForEach(PrompterTheme.allCases) { theme in
                            Text(theme.rawValue).tag(theme)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("提词背景不透明度")
                            Spacer()
                            Text("\(Int(settings.backgroundOpacity * 100))%")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.backgroundOpacity, in: 0.25...1.0, step: 0.05)
                    }

                    Toggle("显示阅读焦点参考线", isOn: $settings.showReadingGuide)

                    if settings.showReadingGuide {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("参考线垂直位置")
                                Spacer()
                                Text("\(Int(settings.readingGuidePosition * 100))%")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(value: $settings.readingGuidePosition, in: 0.18...0.65, step: 0.02)
                        }
                    }

                    Picker("开拍倒计时", selection: $settings.countdownSeconds) {
                        Text("关闭").tag(0)
                        Text("3 秒").tag(3)
                        Text("5 秒").tag(5)
                        Text("10 秒").tag(10)
                    }
                    .pickerStyle(.segmented)
                }

                Section("镜像翻转（适配物理提词器分光镜）") {
                    Toggle("水平镜像翻转", isOn: $settings.isMirroredHorizontally)
                    Toggle("垂直上下翻转", isOn: $settings.isMirroredVertically)
                }
            }
            .navigationTitle("提词参数调节")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}
