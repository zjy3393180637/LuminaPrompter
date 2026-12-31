import AVFoundation
import Foundation

/// 统一管理不同使用场景下的 AVAudioSession，避免画中画悬浮与系统相机/第三方拍摄软件产生音频抢占冲突
final class AudioSessionCoordinator {
    enum Mode: Equatable {
        case idle
        case pipFloating
        case voiceFollow
        case cameraRecording
    }

    static let shared = AudioSessionCoordinator()

    private(set) var currentMode: Mode = .idle
    private var interruptionObserver: NSObjectProtocol?
    private var resetObserver: NSObjectProtocol?

    var onInterruptionBegan: (() -> Void)?
    var onInterruptionEnded: ((_ shouldResume: Bool) -> Void)?

    private init() {
        registerNotifications()
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let resetObserver {
            NotificationCenter.default.removeObserver(resetObserver)
        }
    }

    @discardableResult
    func configure(for mode: Mode) -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            switch mode {
            case .idle:
                currentMode = .idle
                return true

            case .pipFloating:
                // .playback 是系统维持后台画中画的必要类别；
                // .mixWithOthers 允许系统相机、抖音、微信或背景音乐并行运行而不被强制打断。
                try session.setCategory(
                    .playback,
                    mode: .moviePlayback,
                    options: [.mixWithOthers]
                )
                try session.setActive(true, options: [])

            case .voiceFollow:
                try session.setCategory(
                    .playAndRecord,
                    mode: .measurement,
                    options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth]
                )
                try session.setActive(true, options: [])

            case .cameraRecording:
                try session.setCategory(
                    .playAndRecord,
                    mode: .videoRecording,
                    options: [.defaultToSpeaker, .allowBluetooth]
                )
                try session.setActive(true, options: [])
            }

            currentMode = mode
            return true
        } catch {
            print("[AudioSessionCoordinator] Failed to configure mode \(mode): \(error.localizedDescription)")
            return false
        }
    }

    func reactivateCurrentMode() {
        guard currentMode != .idle else { return }
        _ = configure(for: currentMode)
    }

    private func registerNotifications() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let info = notification.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return
            }

            switch type {
            case .began:
                self.onInterruptionBegan?()
            case .ended:
                let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                self.reactivateCurrentMode()
                self.onInterruptionEnded?(options.contains(.shouldResume))
            @unknown default:
                break
            }
        }

        resetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reactivateCurrentMode()
        }
    }
}
