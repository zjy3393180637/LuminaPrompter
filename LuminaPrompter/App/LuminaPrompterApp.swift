import SwiftUI

@main
struct LuminaPrompterApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var scriptStore = ScriptStore()
    @StateObject private var pipEngine = PiPTeleprompterEngine()
    @StateObject private var speechService = SpeechFollowService()
    @StateObject private var remoteService = RemoteControlService()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(scriptStore)
                .environmentObject(pipEngine)
                .environmentObject(speechService)
                .environmentObject(remoteService)
                .preferredColorScheme(.light)
        }
        .onChange(of: scenePhase) { newPhase in
            switch newPhase {
            case .active:
                AudioSessionCoordinator.shared.reactivateCurrentMode()
            case .background:
                // 若开启后台自动画中画，保持音频会话激活以便系统无缝接管画中画
                if scriptStore.settings.autoStartPiPOnBackground && !pipEngine.isPiPActive {
                    _ = AudioSessionCoordinator.shared.configure(for: .pipFloating)
                }
            default:
                break
            }
        }
    }
}
