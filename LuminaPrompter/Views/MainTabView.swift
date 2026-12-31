import SwiftUI

enum MainTab: Hashable {
    case scripts
    case prompter
    case camera
    case settings
}

struct MainTabView: View {
    @EnvironmentObject private var scriptStore: ScriptStore
    @EnvironmentObject private var pipEngine: PiPTeleprompterEngine
    @EnvironmentObject private var speechService: SpeechFollowService
    @EnvironmentObject private var remoteService: RemoteControlService

    @State private var selectedTab: MainTab = .scripts

    var body: some View {
        ZStack {
            // 持久挂载在根视图层级的 AVSampleBufferDisplayLayer 宿主视图：
            // 保持非零尺寸且透明度 >= 0.02（严格大于 UIKit 隐藏阈值），
            // 确保在任意 Tab 都能随时启动画中画，切换页面时不会中断已开启的悬浮窗。
            PiPLayerHostView(engine: pipEngine)
                .frame(width: 240, height: 135)
                .opacity(0.02)
                .allowsHitTesting(false)

            TabView(selection: $selectedTab) {
                ScriptListView(
                    onLaunchPrompter: { startPiPImmediately in
                        selectedTab = .prompter
                        if startPiPImmediately {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                pipEngine.startPiP()
                            }
                        }
                    },
                    onLaunchCamera: {
                        selectedTab = .camera
                    }
                )
                .tabItem {
                    Label("文稿", systemImage: "doc.text.fill")
                }
                .tag(MainTab.scripts)

                TeleprompterStageView()
                    .tabItem {
                        Label("提词悬浮", systemImage: pipEngine.isPiPActive ? "pip.fill" : "pip.enter")
                    }
                    .tag(MainTab.prompter)

                CameraPrompterView()
                    .tabItem {
                        Label("内置拍摄", systemImage: "video.circle.fill")
                    }
                    .tag(MainTab.camera)

                SettingsView()
                    .tabItem {
                        Label("设置", systemImage: "slider.horizontal.3")
                    }
                    .tag(MainTab.settings)
            }
            .tint(Color.accentColor)
        }
        .onAppear {
            syncEngineWithActiveScript(resetScroll: true)
            wireServiceCallbacks()
        }
        .onChange(of: scriptStore.activeScriptID) { _ in
            syncEngineWithActiveScript(resetScroll: true)
        }
        .onChange(of: scriptStore.activeScript?.content) { _ in
            syncEngineWithActiveScript(resetScroll: false)
        }
        .onChange(of: scriptStore.settings) { newSettings in
            pipEngine.update(
                scriptText: scriptStore.activeScript?.content ?? "",
                settings: newSettings,
                resetScroll: false
            )
            remoteService.setVolumeRemoteEnabled(newSettings.volumeButtonRemoteEnabled)
        }
    }

    private func syncEngineWithActiveScript(resetScroll: Bool) {
        let text = scriptStore.activeScript?.content ?? ""
        pipEngine.update(scriptText: text, settings: scriptStore.settings, resetScroll: resetScroll)
        speechService.loadScript(text, currentProgress: resetScroll ? 0 : pipEngine.progress)
    }

    private func wireServiceCallbacks() {
        speechService.onMatchedProgress = { [weak pipEngine] matchedFraction in
            pipEngine?.applyVoiceFollowCharacterFraction(matchedFraction)
        }

        remoteService.onPlayPauseCommand = { [weak pipEngine] in
            pipEngine?.togglePlayPause()
        }
        remoteService.onSkipBackwardCommand = { [weak pipEngine, weak scriptStore, weak speechService] in
            guard let step = scriptStore?.settings.pipSkipSeconds else { return }
            pipEngine?.skip(bySeconds: -step)
            if let p = pipEngine?.progress {
                speechService?.syncManualProgress(p)
            }
        }
        remoteService.onSkipForwardCommand = { [weak pipEngine, weak scriptStore, weak speechService] in
            guard let step = scriptStore?.settings.pipSkipSeconds else { return }
            pipEngine?.skip(bySeconds: step)
            if let p = pipEngine?.progress {
                speechService?.syncManualProgress(p)
            }
        }
        remoteService.onVolumeShutterTriggered = { [weak pipEngine, weak scriptStore, weak speechService] in
            guard let store = scriptStore else { return }
            switch store.settings.volumeButtonAction {
            case .togglePlayPause:
                pipEngine?.togglePlayPause()
            case .rewindLines:
                pipEngine?.skip(bySeconds: -3.0)
                if let p = pipEngine?.progress {
                    speechService?.syncManualProgress(p)
                }
            case .cycleSpeed:
                let presets: [Double] = [36, 52, 72, 96]
                let current = store.settings.scrollSpeed
                let next = presets.first(where: { $0 > current + 4 }) ?? presets[0]
                store.settings.scrollSpeed = next
            }
        }

        remoteService.registerMediaRemoteCommands()
        remoteService.setVolumeRemoteEnabled(scriptStore.settings.volumeButtonRemoteEnabled)
    }
}
