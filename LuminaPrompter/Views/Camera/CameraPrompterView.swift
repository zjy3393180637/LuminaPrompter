import AVFoundation
import SwiftUI
import UIKit

struct CameraPrompterView: View {
    @EnvironmentObject private var scriptStore: ScriptStore
    @EnvironmentObject private var pipEngine: PiPTeleprompterEngine
    @EnvironmentObject private var speechService: SpeechFollowService

    @StateObject private var cameraService = CameraRecorderService()

    @State private var showOverlay: Bool = true
    @State private var showQuickSettings: Bool = false
    @State private var dragStartHeightRatio: Double? = nil

    private var currentScript: PrompterScript? {
        scriptStore.activeScript
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                if cameraService.permissionDenied {
                    permissionDeniedView
                } else {
                    CameraPreviewView(session: cameraService.session)
                        .ignoresSafeArea()
                }

                VStack(spacing: 0) {
                    // 紧贴前置镜头与灵动岛下方的半透明悬浮提词窗（最大程度减少视线偏移）
                    if showOverlay {
                        floatingOverlayBox(totalHeight: geo.size.height)
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                    }

                    // 提示条与录制状态
                    cameraAlertsBar
                        .padding(.top, 8)

                    Spacer()

                    // 底部拍摄与提词联动控制栏
                    cameraBottomDock
                }

                if pipEngine.countdownRemaining > 0 {
                    ZStack {
                        Color.black.opacity(0.45).ignoresSafeArea()
                        Text("\(pipEngine.countdownRemaining)")
                            .font(.system(size: 86, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
        .task {
            if pipEngine.isPiPActive {
                pipEngine.stopPiP()
            }
            if speechService.isListening {
                speechService.stop()
                pipEngine.setVoiceFollowActive(false)
            }
            await cameraService.prepareAndStart(resolution: scriptStore.settings.cameraResolution)
        }
        .onDisappear {
            if cameraService.isRecording {
                cameraService.stopRecording()
            }
            pipEngine.pause(keepPiP: false)
            cameraService.stopSession()
            _ = AudioSessionCoordinator.shared.configure(for: .pipFloating)
        }
        .sheet(isPresented: $showQuickSettings) {
            QuickSettingsSheet(settings: $scriptStore.settings)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Top Lens-Aligned Floating Teleprompter Box

    private func floatingOverlayBox(totalHeight: CGFloat) -> some View {
        let ratio = min(max(scriptStore.settings.cameraOverlayHeightRatio, 0.22), 0.54)
        let boxHeight = max(145, totalHeight * ratio)

        return VStack(spacing: 0) {
            // 迷你顶部栏：标题 + 透明度微调 + 隐藏按钮
            HStack(spacing: 8) {
                Text(currentScript?.title ?? "未选择文稿")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                    Slider(value: $scriptStore.settings.backgroundOpacity, in: 0.25...0.95, step: 0.05)
                        .frame(width: 72)
                        .tint(Color.accentColor)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showOverlay = false
                    }
                } label: {
                    Image(systemName: "eye.slash.fill")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.45))

            PrompterScrollCanvas(
                text: currentScript?.content ?? "",
                settings: scriptStore.settings,
                progress: pipEngine.progress,
                isCompactOverlay: true,
                onManualScrub: { newProgress in
                    pipEngine.seek(toProgress: newProgress)
                },
                onTapCanvas: {
                    pipEngine.togglePlayPause()
                }
            )
            .frame(height: boxHeight - 44)

            // 底部高度拖拽手柄
            HStack {
                Spacer()
                Capsule()
                    .fill(Color.white.opacity(0.48))
                    .frame(width: 44, height: 4)
                Spacer()
            }
            .frame(height: 18)
            .background(Color.black.opacity(0.35))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if dragStartHeightRatio == nil {
                            dragStartHeightRatio = scriptStore.settings.cameraOverlayHeightRatio
                        }
                        let base = dragStartHeightRatio ?? 0.34
                        let deltaRatio = Double(value.translation.height / max(1, totalHeight))
                        scriptStore.settings.cameraOverlayHeightRatio = min(max(base + deltaRatio, 0.22), 0.54)
                    }
                    .onEnded { _ in
                        dragStartHeightRatio = nil
                    }
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
    }

    // MARK: - Alerts & Recording Indicator

    private var cameraAlertsBar: some View {
        VStack(spacing: 6) {
            if cameraService.isRecording {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 9, height: 9)
                    Text("REC \(cameraService.formattedDuration)")
                        .font(.caption.monospacedDigit().bold())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.68), in: Capsule())
            }

            if let toast = cameraService.statusToast {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.75), in: Capsule())
                .onTapGesture { cameraService.statusToast = nil }
            }

            if let error = cameraService.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
                .onTapGesture { cameraService.errorMessage = nil }
            }
        }
    }

    // MARK: - Bottom Camera Dock

    private var cameraBottomDock: some View {
        VStack(spacing: 14) {
            // 顶部快捷参数芯片行
            HStack(spacing: 10) {
                Button {
                    let next: CameraResolutionPreset = (cameraService.resolution == .hd1080p) ? .uhd4K : .hd1080p
                    scriptStore.settings.cameraResolution = next
                    cameraService.setResolution(next)
                } label: {
                    Text(cameraService.resolution == .uhd4K ? "4K" : "1080P")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.55), in: Capsule())
                }
                .disabled(cameraService.isRecording)

                if !showOverlay {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showOverlay = true
                        }
                    } label: {
                        Label("显示提词窗", systemImage: "eye.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.black)
                    }
                }

                if cameraService.cameraPosition == .back {
                    Button {
                        cameraService.toggleTorch()
                    } label: {
                        Image(systemName: cameraService.isTorchOn ? "bolt.fill" : "bolt.slash.fill")
                            .font(.caption.bold())
                            .padding(8)
                            .background(
                                Circle().fill(cameraService.isTorchOn ? Color.yellow : Color.black.opacity(0.55))
                            )
                            .foregroundStyle(cameraService.isTorchOn ? .black : .white)
                    }
                }

                Spacer()

                Button {
                    pipEngine.resetToTop()
                } label: {
                    Label("回顶", systemImage: "backward.end.fill")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.55), in: Capsule())
                }

                Button {
                    showQuickSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline)
                        .padding(8)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
            }
            .foregroundStyle(.white)

            // 录制主按钮行
            HStack(spacing: 32) {
                Button {
                    pipEngine.togglePlayPause()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: pipEngine.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title2)
                        Text(pipEngine.isPlaying ? "暂停词" : "滚台词")
                            .font(.caption2)
                    }
                    .foregroundStyle(.white)
                    .frame(width: 56)
                }

                // 红点录制快门（与倒计时、台词滚动同步联动）
                Button {
                    handleRecordTap()
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 4)
                            .frame(width: 72, height: 72)

                        if cameraService.isRecording {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.red)
                                .frame(width: 30, height: 30)
                        } else {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 58, height: 58)
                        }
                    }
                }
                .disabled(cameraService.permissionDenied)

                Button {
                    cameraService.switchCamera()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                            .font(.title2)
                        Text(cameraService.cameraPosition == .front ? "切后置" : "切前置")
                            .font(.caption2)
                    }
                    .foregroundStyle(.white)
                    .frame(width: 56)
                }
                .disabled(cameraService.isRecording)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.75)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var permissionDeniedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "video.slash.fill")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("需要摄像头访问权限")
                .font(.headline)
                .foregroundStyle(.white)
            Text("若仅使用「画中画悬浮」配合 iPhone 原生相机，可无需开启此权限；如需 App 内直接拍摄，请前往系统设置授权。")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button("前往系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func handleRecordTap() {
        if pipEngine.countdownRemaining > 0 {
            pipEngine.pause(keepPiP: false)
            return
        }

        if cameraService.isRecording {
            cameraService.stopRecording()
            pipEngine.pause(keepPiP: false)
        } else {
            pipEngine.startWithOptionalCountdown { [weak cameraService] in
                guard let cameraService, !cameraService.isRecording else { return }
                cameraService.startRecording()
            }
        }
    }
}
