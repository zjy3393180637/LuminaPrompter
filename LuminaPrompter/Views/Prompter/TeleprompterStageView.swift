import SwiftUI

struct TeleprompterStageView: View {
    @EnvironmentObject private var scriptStore: ScriptStore
    @EnvironmentObject private var pipEngine: PiPTeleprompterEngine
    @EnvironmentObject private var speechService: SpeechFollowService
    @EnvironmentObject private var remoteService: RemoteControlService

    @State private var isShowingQuickSettings: Bool = false
    @State private var isControlDockExpanded: Bool = true
    @State private var showChrome: Bool = true

    private var currentScript: PrompterScript? {
        scriptStore.activeScript
    }

    private var currentText: String {
        currentScript?.content ?? ""
    }

    var body: some View {
        ZStack {
            // 核心滚动提词舞台
            PrompterScrollCanvas(
                text: currentText,
                settings: scriptStore.settings,
                progress: pipEngine.progress,
                isCompactOverlay: false,
                onManualScrub: { newProgress in
                    pipEngine.seek(toProgress: newProgress)
                    speechService.syncManualProgress(newProgress)
                },
                onTapCanvas: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showChrome.toggle()
                    }
                }
            )
            .ignoresSafeArea(edges: .horizontal)

            // 倒计时全屏蒙层
            if pipEngine.countdownRemaining > 0 {
                countdownOverlay
            }

            // 顶部与底部悬浮控制层
            if showChrome {
                VStack(spacing: 0) {
                    topControlBar
                    statusBanners
                    Spacer()
                    bottomControlDeck
                }
                .transition(.opacity)
            } else {
                // 沉浸隐藏模式下的极简悬浮操作角标
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showChrome = true
                            }
                        } label: {
                            Label("显示控制栏", systemImage: "eye.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    Spacer()
                }
            }

            // 硬件蓝牙遥控 & 外接键盘桥接层
            RemoteHardwareBridgeView(
                remoteService: remoteService,
                volumeRemoteEnabled: scriptStore.settings.volumeButtonRemoteEnabled,
                onTogglePlay: { pipEngine.togglePlayPause() },
                onSpeedUp: { adjustSpeed(by: 8) },
                onSpeedDown: { adjustSpeed(by: -8) },
                onRewind: {
                    pipEngine.skip(bySeconds: -scriptStore.settings.pipSkipSeconds)
                    speechService.syncManualProgress(pipEngine.progress)
                },
                onForward: {
                    pipEngine.skip(bySeconds: scriptStore.settings.pipSkipSeconds)
                    speechService.syncManualProgress(pipEngine.progress)
                },
                onResetTop: {
                    pipEngine.resetToTop()
                    speechService.syncManualProgress(0)
                },
                onTogglePiP: { pipEngine.togglePiP() }
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
        }
        .sheet(isPresented: $isShowingQuickSettings) {
            QuickSettingsSheet(settings: $scriptStore.settings)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 10) {
            // 文稿快速切换菜单
            Menu {
                ForEach(scriptStore.sortedScripts) { script in
                    Button {
                        let changed = scriptStore.activeScript?.id != script.id
                        scriptStore.selectScript(script)
                        pipEngine.update(scriptText: script.content, settings: scriptStore.settings, resetScroll: changed)
                        speechService.loadScript(script.content, currentProgress: changed ? 0 : pipEngine.progress)
                    } label: {
                        HStack {
                            Text(script.title)
                            if script.id == currentScript?.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text.fill")
                        .font(.caption)
                    Text(currentScript?.title ?? "选择文稿")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .foregroundStyle(.primary)

            Spacer()

            // 一键开启/关闭系统画中画悬浮窗
            Button {
                pipEngine.togglePiP()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: pipEngine.isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.subheadline.weight(.semibold))
                    Text(pipEngine.isPiPActive ? "悬浮中" : "画中画")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(
                    Capsule().fill(pipEngine.isPiPActive ? Color.green : Color.accentColor)
                )
                .foregroundStyle(.white)
            }

            Button {
                isShowingQuickSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .padding(9)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - Live Status Banners

    private var statusBanners: some View {
        VStack(spacing: 6) {
            if pipEngine.isPiPActive {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                    Text("画中画已悬浮：现在可切到系统相机或抖音拍摄，悬浮窗内可直接暂停/回退")
                        .font(.caption2)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 14)
            }

            if speechService.isListening {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .foregroundStyle(.green)
                    Text(
                        speechService.lastRecognizedSnippet.isEmpty
                        ? "语音跟随已开启，请自然朗读台词..."
                        : "识别到：「\(speechService.lastRecognizedSnippet)」"
                    )
                    .font(.caption)
                    .lineLimit(1)
                    Spacer()
                    Button("停止") {
                        stopVoiceFollow()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 14)
            }

            if let message = pipEngine.statusMessage ?? speechService.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.caption)
                        .lineLimit(3)
                    Spacer()
                    Button {
                        pipEngine.statusMessage = nil
                        speechService.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 14)
            }
        }
    }

    // MARK: - Bottom Control Deck

    private var bottomControlDeck: some View {
        VStack(spacing: 12) {
            // 进度滑块
            HStack(spacing: 10) {
                Text("\(Int(pipEngine.progress * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { pipEngine.progress },
                        set: { newVal in
                            pipEngine.seek(toProgress: newVal)
                            speechService.syncManualProgress(newVal)
                        }
                    ),
                    in: 0...1
                )
                .tint(Color.accentColor)

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        isControlDockExpanded.toggle()
                    }
                } label: {
                    Image(systemName: isControlDockExpanded ? "chevron.down.circle.fill" : "chevron.up.circle.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }

            // 核心播控行
            HStack(spacing: 18) {
                Button {
                    pipEngine.resetToTop()
                    speechService.syncManualProgress(0)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                }

                Button {
                    pipEngine.skip(bySeconds: -scriptStore.settings.pipSkipSeconds)
                    speechService.syncManualProgress(pipEngine.progress)
                } label: {
                    Image(systemName: "gobackward.5")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                }

                // 主播放/暂停大按钮
                Button {
                    if speechService.isListening {
                        stopVoiceFollow()
                    } else {
                        pipEngine.togglePlayPause()
                    }
                } label: {
                    Image(systemName: (pipEngine.isPlaying || pipEngine.countdownRemaining > 0) ? "pause.fill" : "play.fill")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .background(Circle().fill(Color.accentColor))
                }

                Button {
                    pipEngine.skip(bySeconds: scriptStore.settings.pipSkipSeconds)
                    speechService.syncManualProgress(pipEngine.progress)
                } label: {
                    Image(systemName: "goforward.5")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                }

                // 语音智能跟随按钮
                Button {
                    toggleVoiceFollow()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: speechService.isListening ? "waveform.circle.fill" : "waveform.circle")
                            .font(.title2)
                            .foregroundStyle(speechService.isListening ? .green : .primary)
                        Text("声控")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(speechService.isListening ? .green : .secondary)
                    }
                    .frame(width: 44, height: 40)
                }
            }
            .foregroundStyle(.primary)

            // 展开后的快速调速 / 字号 / 镜像 / 画中画画幅条
            if isControlDockExpanded {
                VStack(spacing: 10) {
                    // 速度条
                    HStack(spacing: 8) {
                        Image(systemName: "hare.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("速度")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $scriptStore.settings.scrollSpeed, in: 16...180, step: 2)
                            .tint(Color.accentColor)
                        Text(scriptStore.settings.speedMultiplierText)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .frame(width: 38, alignment: .trailing)
                    }

                    // 快捷参数行：字号 -/+、镜像、焦点线、PiP 画幅切换
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Button {
                                scriptStore.settings.fontSize = max(18, scriptStore.settings.fontSize - 2)
                            } label: {
                                Text("A-")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                            }
                            Text("\(Int(scriptStore.settings.fontSize))")
                                .font(.caption2.monospacedDigit())
                                .frame(minWidth: 22)
                            Button {
                                scriptStore.settings.fontSize = min(68, scriptStore.settings.fontSize + 2)
                            } label: {
                                Text("A+")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                            }
                        }

                        Button {
                            scriptStore.settings.isMirroredHorizontally.toggle()
                        } label: {
                            Label("镜像", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(
                                        scriptStore.settings.isMirroredHorizontally
                                        ? Color.accentColor
                                        : Color.primary.opacity(0.08)
                                    )
                                )
                                .foregroundStyle(scriptStore.settings.isMirroredHorizontally ? .white : .primary)
                        }

                        Spacer()

                        Menu {
                            ForEach(PiPAspectPreset.allCases) { preset in
                                Button {
                                    scriptStore.settings.pipAspectPreset = preset
                                } label: {
                                    HStack {
                                        Text(preset.rawValue)
                                        if preset == scriptStore.settings.pipAspectPreset {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label(scriptStore.settings.pipAspectPreset.shortTitle, systemImage: "aspectratio")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    // MARK: - Countdown Overlay

    private var countdownOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Text("\(pipEngine.countdownRemaining)")
                    .font(.system(size: 88, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                Text("准备口播，即将开始滚动")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))
                Button("取消") {
                    pipEngine.pause(keepPiP: true)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Actions

    private func toggleVoiceFollow() {
        if speechService.isListening {
            stopVoiceFollow()
        } else {
            pipEngine.pause(keepPiP: true)
            pipEngine.setVoiceFollowActive(true)
            speechService.toggle(
                scriptText: currentText,
                currentProgress: pipEngine.progress,
                language: scriptStore.settings.speechLanguage
            )
        }
    }

    private func stopVoiceFollow() {
        speechService.stop()
        pipEngine.setVoiceFollowActive(false)
    }

    private func adjustSpeed(by delta: Double) {
        scriptStore.settings.scrollSpeed = min(max(scriptStore.settings.scrollSpeed + delta, 16), 180)
    }
}
