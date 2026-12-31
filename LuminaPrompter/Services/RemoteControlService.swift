import AVFoundation
import Foundation
import MediaPlayer
import SwiftUI
import UIKit

/// 蓝牙遥控器、自拍杆音量快门与外接蓝牙键盘控制服务：
/// 1. 音量键/蓝牙自拍杆：通过 AVAudioSession.outputVolume KVO + 隐形 MPVolumeView 复位，支持连续触发
/// 2. 蓝牙耳机 / 锁屏媒体控制：MPRemoteCommandCenter（播放/暂停/回退/前进）
/// 3. 外接蓝牙键盘 / 翻页笔：通过 UIKeyCommand 捕获空格、方向键、R/P 快捷键
@MainActor
final class RemoteControlService: ObservableObject {
    @Published private(set) var lastTriggerDescription: String?

    var onVolumeShutterTriggered: (() -> Void)?
    var onPlayPauseCommand: (() -> Void)?
    var onSkipBackwardCommand: (() -> Void)?
    var onSkipForwardCommand: (() -> Void)?

    private var volumeObservation: NSKeyValueObservation?
    private var isResettingVolume: Bool = false
    private var lastTriggerTime: CFTimeInterval = 0
    private var baselineVolume: Float = 0.5
    private weak var hiddenVolumeSlider: UISlider?
    private var mediaCommandsRegistered: Bool = false

    func bindHiddenVolumeSlider(_ slider: UISlider?) {
        hiddenVolumeSlider = slider
    }

    func setVolumeRemoteEnabled(_ enabled: Bool) {
        if enabled {
            startVolumeObservation()
        } else {
            stopVolumeObservation()
        }
    }

    func registerMediaRemoteCommands() {
        guard !mediaCommandsRegistered else { return }
        mediaCommandsRegistered = true

        let center = MPRemoteCommandCenter.shared()
        center.togglePlayPauseCommand.isEnabled = true
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: 4)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: 4)]

        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.lastTriggerDescription = "蓝牙媒体键：播放/暂停"
                self?.onPlayPauseCommand?()
            }
            return .success
        }
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.lastTriggerDescription = "蓝牙媒体键：播放"
                self?.onPlayPauseCommand?()
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.lastTriggerDescription = "蓝牙媒体键：暂停"
                self?.onPlayPauseCommand?()
            }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.lastTriggerDescription = "蓝牙媒体键：回退"
                self?.onSkipBackwardCommand?()
            }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.lastTriggerDescription = "蓝牙媒体键：前进"
                self?.onSkipForwardCommand?()
            }
            return .success
        }
    }

    func unregisterMediaRemoteCommands() {
        guard mediaCommandsRegistered else { return }
        mediaCommandsRegistered = false
        let center = MPRemoteCommandCenter.shared()
        center.togglePlayPauseCommand.removeTarget(nil)
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.skipBackwardCommand.removeTarget(nil)
        center.skipForwardCommand.removeTarget(nil)
    }

    private func startVolumeObservation() {
        guard volumeObservation == nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true)

        let current = session.outputVolume
        baselineVolume = min(max(current, 0.2), 0.8)
        if current >= 0.92 || current <= 0.08 {
            resetSystemVolumeSilently(to: baselineVolume)
        }

        volumeObservation = session.observe(\.outputVolume, options: [.new, .old]) { [weak self] _, change in
            guard let newVal = change.newValue,
                  let oldVal = change.oldValue,
                  abs(newVal - oldVal) > 0.001 else {
                return
            }

            Task { @MainActor [weak self] in
                guard let self, !self.isResettingVolume else { return }
                let now = CACurrentMediaTime()
                guard now - self.lastTriggerTime > 0.28 else { return }
                self.lastTriggerTime = now

                self.lastTriggerDescription = "蓝牙自拍杆/音量键已触发"
                self.onVolumeShutterTriggered?()
                self.resetSystemVolumeSilently(to: self.baselineVolume)
            }
        }
    }

    private func stopVolumeObservation() {
        volumeObservation?.invalidate()
        volumeObservation = nil
    }

    private func resetSystemVolumeSilently(to value: Float) {
        guard let slider = hiddenVolumeSlider else { return }
        isResettingVolume = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self, weak slider] in
            slider?.setValue(value, animated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                self?.isResettingVolume = false
            }
        }
    }
}

// MARK: - Hidden MPVolumeView & Hardware Keyboard Shortcut Host

struct RemoteHardwareBridgeView: UIViewControllerRepresentable {
    let remoteService: RemoteControlService
    let volumeRemoteEnabled: Bool
    var onTogglePlay: () -> Void
    var onSpeedUp: () -> Void
    var onSpeedDown: () -> Void
    var onRewind: () -> Void
    var onForward: () -> Void
    var onResetTop: () -> Void
    var onTogglePiP: () -> Void

    func makeUIViewController(context: Context) -> RemoteKeyCommandViewController {
        let vc = RemoteKeyCommandViewController()
        vc.onSliderReady = { [weak remoteService] slider in
            remoteService?.bindHiddenVolumeSlider(slider)
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: RemoteKeyCommandViewController, context: Context) {
        uiViewController.setVolumeViewActive(volumeRemoteEnabled)
        uiViewController.onTogglePlay = onTogglePlay
        uiViewController.onSpeedUp = onSpeedUp
        uiViewController.onSpeedDown = onSpeedDown
        uiViewController.onRewind = onRewind
        uiViewController.onForward = onForward
        uiViewController.onResetTop = onResetTop
        uiViewController.onTogglePiP = onTogglePiP
    }
}

final class RemoteKeyCommandViewController: UIViewController {
    var onSliderReady: ((UISlider?) -> Void)?
    var onTogglePlay: (() -> Void)?
    var onSpeedUp: (() -> Void)?
    var onSpeedDown: (() -> Void)?
    var onRewind: (() -> Void)?
    var onForward: (() -> Void)?
    var onResetTop: (() -> Void)?
    var onTogglePiP: (() -> Void)?

    private var volumeView: MPVolumeView?

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    func setVolumeViewActive(_ active: Bool) {
        if active {
            if volumeView == nil {
                let mv = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 120, height: 40))
                mv.alpha = 0.001
                view.addSubview(mv)
                volumeView = mv
                let slider = mv.subviews.compactMap { $0 as? UISlider }.first
                onSliderReady?(slider)
            }
        } else if let existing = volumeView {
            existing.removeFromSuperview()
            volumeView = nil
            onSliderReady?(nil)
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: " ", modifierFlags: [], action: #selector(handleTogglePlay)),
            UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(handleTogglePlay)),
            UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(handleSpeedUp)),
            UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(handleSpeedDown)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(handleRewind)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(handleForward)),
            UIKeyCommand(input: UIKeyCommand.inputPageUp, modifierFlags: [], action: #selector(handleRewind)),
            UIKeyCommand(input: UIKeyCommand.inputPageDown, modifierFlags: [], action: #selector(handleForward)),
            UIKeyCommand(input: "r", modifierFlags: [], action: #selector(handleResetTop)),
            UIKeyCommand(input: "p", modifierFlags: [], action: #selector(handleTogglePiP))
        ]
    }

    @objc private func handleTogglePlay() { onTogglePlay?() }
    @objc private func handleSpeedUp() { onSpeedUp?() }
    @objc private func handleSpeedDown() { onSpeedDown?() }
    @objc private func handleRewind() { onRewind?() }
    @objc private func handleForward() { onForward?() }
    @objc private func handleResetTop() { onResetTop?() }
    @objc private func handleTogglePiP() { onTogglePiP?() }
}
