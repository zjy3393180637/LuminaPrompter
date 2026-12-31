import AVFoundation
import AVKit
import Combine
import CoreMedia
import Foundation
import UIKit

/// 跨渲染线程、AVKit 回调线程与主线程共享的线程安全渲染内核
private final class PiPRenderCore: @unchecked Sendable {
    struct SnapshotState {
        var text: String = ""
        var settings: PrompterSettings = PrompterSettings()
        var isPlaying: Bool = false
        var isPiPActive: Bool = false
        var countdownRemaining: Int = 0
        var isVoiceFollowActive: Bool = false
        var scrollOffset: CGFloat = 0
        var maxScrollOffset: CGFloat = 1
        var targetVoiceOffset: CGFloat? = nil
        var lastTickTimestamp: CFTimeInterval = CACurrentMediaTime()
        var lastStaticRenderTimestamp: CFTimeInterval = 0
        var lastPublishedProgress: Double = -1
        var needsImmediateFrame: Bool = true
        var lastRenderSize: CGSize = PiPAspectPreset.ultraWideBanner.renderSize
    }

    let displayLayer = AVSampleBufferDisplayLayer()
    let renderQueue = DispatchQueue(label: "com.luminaprompter.pip.render", qos: .userInteractive)
    let renderer = PiPFrameRenderer()

    private let lock = NSLock()
    private var state = SnapshotState()

    func withLock<T>(_ body: (inout SnapshotState) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&state)
    }

    func makeRenderConfig() -> PiPFrameRenderer.RenderConfiguration {
        withLock { s in
            let scaledFontSize = CGFloat(s.settings.fontSize * s.settings.pipFontScale * 1.15)
            return PiPFrameRenderer.RenderConfiguration(
                text: s.text,
                renderSize: s.settings.pipAspectPreset.renderSize,
                fontSize: min(max(scaledFontSize, 24), 88),
                lineSpacing: CGFloat(s.settings.lineSpacing * 1.15),
                horizontalPadding: CGFloat(s.settings.horizontalPadding * 1.25),
                theme: s.settings.theme,
                showReadingGuide: s.settings.showReadingGuide,
                readingGuidePosition: CGFloat(s.settings.readingGuidePosition),
                isMirroredHorizontally: s.settings.isMirroredHorizontally,
                isMirroredVertically: s.settings.isMirroredVertically
            )
        }
    }

    func estimatedTotalPlaybackSeconds() -> Double {
        withLock { s in
            let speed = max(s.settings.scrollSpeed, 10)
            return max(20.0, Double(s.maxScrollOffset) / speed)
        }
    }

    func renderSingleFrame(now: CFTimeInterval) {
        let snapshot = withLock { s -> (PiPFrameRenderer.RenderConfiguration, PiPFrameRenderer.FrameOverlayState) in
            s.needsImmediateFrame = false
            s.lastStaticRenderTimestamp = now

            let renderSize = s.settings.pipAspectPreset.renderSize
            let scaledFontSize = CGFloat(s.settings.fontSize * s.settings.pipFontScale * 1.15)
            let config = PiPFrameRenderer.RenderConfiguration(
                text: s.text,
                renderSize: renderSize,
                fontSize: min(max(scaledFontSize, 24), 88),
                lineSpacing: CGFloat(s.settings.lineSpacing * 1.15),
                horizontalPadding: CGFloat(s.settings.horizontalPadding * 1.25),
                theme: s.settings.theme,
                showReadingGuide: s.settings.showReadingGuide,
                readingGuidePosition: CGFloat(s.settings.readingGuidePosition),
                isMirroredHorizontally: s.settings.isMirroredHorizontally,
                isMirroredVertically: s.settings.isMirroredVertically
            )

            let currentProgress = s.maxScrollOffset > 0 ? (s.scrollOffset / s.maxScrollOffset) : 0
            let overlay = PiPFrameRenderer.FrameOverlayState(
                scrollOffset: s.scrollOffset,
                progress: currentProgress,
                isPlaying: s.isPlaying,
                countdownRemaining: s.countdownRemaining,
                isVoiceFollowActive: s.isVoiceFollowActive,
                speedMultiplierText: s.settings.speedMultiplierText
            )
            return (config, overlay)
        }

        let pts = CMClockGetTime(CMClockGetHostTimeClock())
        guard let sampleBuffer = renderer.renderSampleBuffer(
            config: snapshot.0,
            overlay: snapshot.1,
            presentationTime: pts
        ) else {
            return
        }

        let newMax = renderer.maxScrollOffset
        withLock { s in
            if abs(s.maxScrollOffset - newMax) > 0.5 {
                s.maxScrollOffset = newMax
                s.scrollOffset = min(s.scrollOffset, newMax)
            }
        }

        enqueueSampleBuffer(sampleBuffer)
    }

    func enqueueSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        if #available(iOS 17.0, *) {
            let videoRenderer = displayLayer.sampleBufferRenderer
            if videoRenderer.status == .failed {
                videoRenderer.flush()
            }
            if videoRenderer.isReadyForMoreMediaData {
                videoRenderer.enqueue(sampleBuffer)
            }
        } else {
            if displayLayer.status == .failed {
                displayLayer.flush()
            }
            if displayLayer.isReadyForMoreMediaData {
                displayLayer.enqueue(sampleBuffer)
            }
        }
    }

    func flushDisplayLayer(removingImage: Bool) {
        if #available(iOS 17.0, *) {
            displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: removingImage, completionHandler: nil)
        } else {
            if removingImage {
                displayLayer.flushAndRemoveImage()
            } else {
                displayLayer.flush()
            }
        }
    }
}

/// 核心画中画提词引擎：
/// - 驱动 AVSampleBufferDisplayLayer + AVPictureInPictureController 系统级悬浮画中画
/// - 采用后台安全的 DispatchSourceTimer（规避 CADisplayLink 进后台冻结问题）
/// - 支持 PiP 悬浮窗内原生播放/暂停、±回退/快进、自动后台弹出、动态切换画幅比例与语音跟随同步
@MainActor
final class PiPTeleprompterEngine: NSObject, ObservableObject {
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isPiPActive: Bool = false
    @Published private(set) var isPiPPossible: Bool = false
    @Published private(set) var isPiPSupported: Bool = AVPictureInPictureController.isPictureInPictureSupported()
    @Published private(set) var countdownRemaining: Int = 0
    @Published private(set) var progress: Double = 0.0
    @Published private(set) var isVoiceFollowActive: Bool = false
    @Published var statusMessage: String?

    nonisolated private let core = PiPRenderCore()

    var displayLayer: AVSampleBufferDisplayLayer {
        core.displayLayer
    }

    private var pipController: AVPictureInPictureController?
    private var pipPossibleObserver: NSKeyValueObservation?
    private var pipActiveObserver: NSKeyValueObservation?
    private var controlTimebase: CMTimebase?

    private var renderTimer: DispatchSourceTimer?
    private var countdownTask: Task<Void, Never>?

    override init() {
        super.init()
        configureDisplayLayer()
        configureAudioInterruptionCallbacks()
        startRenderLoop()
    }

    deinit {
        renderTimer?.cancel()
        renderTimer = nil
        countdownTask?.cancel()
        pipPossibleObserver?.invalidate()
        pipActiveObserver?.invalidate()
    }

    // MARK: - Setup & Configuration

    private func configureDisplayLayer() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor

        var timebase: CMTimebase?
        let status = CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &timebase
        )
        if status == noErr, let timebase {
            CMTimebaseSetTime(timebase, time: .zero)
            CMTimebaseSetRate(timebase, rate: 0.0)
            displayLayer.controlTimebase = timebase
            self.controlTimebase = timebase
        }
    }

    private func configureAudioInterruptionCallbacks() {
        AudioSessionCoordinator.shared.onInterruptionBegan = { [weak self] in
            Task { @MainActor in
                self?.pause(keepPiP: true)
            }
        }
        AudioSessionCoordinator.shared.onInterruptionEnded = { [weak self] _ in
            Task { @MainActor in
                self?.requestImmediateRedraw()
            }
        }
    }

    /// 当 PiPLayerHostView 挂载到窗口视图树后调用，完成 AVPictureInPictureController 初始化
    func attachToWindowIfNeeded() {
        guard pipController == nil else {
            requestImmediateRedraw()
            return
        }

        _ = AudioSessionCoordinator.shared.configure(for: .pipFloating)
        isPiPSupported = AVPictureInPictureController.isPictureInPictureSupported()

        guard isPiPSupported else {
            statusMessage = "当前环境不支持系统画中画（请使用 iPhone 真机并在系统设置中开启「画中画」）。"
            return
        }

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.requiresLinearPlayback = false

        let autoStart = core.withLock { $0.settings.autoStartPiPOnBackground }
        controller.canStartPictureInPictureAutomaticallyFromInline = autoStart

        pipPossibleObserver = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            let possible = ctrl.isPictureInPicturePossible
            Task { @MainActor in
                self?.isPiPPossible = possible
            }
        }
        pipActiveObserver = controller.observe(\.isPictureInPictureActive, options: [.initial, .new]) { [weak self] ctrl, _ in
            let active = ctrl.isPictureInPictureActive
            Task { @MainActor in
                self?.isPiPActive = active
                self?.core.withLock { $0.isPiPActive = active }
            }
        }

        pipController = controller
        renderAndPushFrameSynchronously()
    }

    /// 更新当前文稿内容与提词参数
    func update(scriptText: String, settings: PrompterSettings, resetScroll: Bool = false) {
        var aspectChanged = false
        let oldRatio: CGFloat = core.withLock { s in
            let currentRatio = s.maxScrollOffset > 1 ? (s.scrollOffset / s.maxScrollOffset) : 0
            aspectChanged = (s.lastRenderSize != settings.pipAspectPreset.renderSize)
            s.text = scriptText
            s.settings = settings
            s.lastRenderSize = settings.pipAspectPreset.renderSize
            if resetScroll {
                s.scrollOffset = 0
                s.targetVoiceOffset = nil
            }
            s.needsImmediateFrame = true
            return currentRatio
        }

        pipController?.canStartPictureInPictureAutomaticallyFromInline = settings.autoStartPiPOnBackground
        updateIdleTimer()

        if resetScroll {
            progress = 0
        }

        if aspectChanged {
            core.flushDisplayLayer(removingImage: true)
        }

        let coreRef = self.core
        coreRef.renderQueue.async { [weak self] in
            let config = coreRef.makeRenderConfig()
            coreRef.renderer.prepareLayout(for: config)
            let newMax = coreRef.renderer.maxScrollOffset
            coreRef.withLock { s in
                s.maxScrollOffset = newMax
                if !resetScroll {
                    s.scrollOffset = min(max(oldRatio * newMax, 0), newMax)
                }
                s.needsImmediateFrame = true
            }
            coreRef.renderSingleFrame(now: CACurrentMediaTime())
            Task { @MainActor in
                self?.pipController?.invalidatePlaybackState()
            }
        }
    }

    // MARK: - Playback Controls

    func togglePlayPause() {
        if countdownRemaining > 0 {
            cancelCountdown()
            return
        }
        if isPlaying {
            pause(keepPiP: true)
        } else {
            startWithOptionalCountdown()
        }
    }

    func startWithOptionalCountdown(onPlaybackStarted: (() -> Void)? = nil) {
        let seconds = core.withLock { $0.settings.countdownSeconds }
        if seconds <= 0 || isPlaying {
            playImmediately()
            onPlaybackStarted?()
            return
        }

        cancelCountdown()
        countdownRemaining = seconds
        core.withLock {
            $0.countdownRemaining = seconds
            $0.needsImmediateFrame = true
        }
        requestImmediateRedraw()

        countdownTask = Task { [weak self] in
            guard let self else { return }
            for remaining in stride(from: seconds, through: 1, by: -1) {
                if Task.isCancelled { return }
                self.countdownRemaining = remaining
                self.core.withLock {
                    $0.countdownRemaining = remaining
                    $0.needsImmediateFrame = true
                }
                self.requestImmediateRedraw()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if Task.isCancelled { return }
            self.countdownRemaining = 0
            self.core.withLock {
                $0.countdownRemaining = 0
                $0.needsImmediateFrame = true
            }
            self.playImmediately()
            onPlaybackStarted?()
        }
    }

    func playImmediately() {
        cancelCountdown()
        let atEnd = core.withLock { $0.scrollOffset >= $0.maxScrollOffset - 2 }
        if atEnd {
            seek(toProgress: 0)
        }

        if !isVoiceFollowActive {
            _ = AudioSessionCoordinator.shared.configure(for: .pipFloating)
        }

        isPlaying = true
        core.withLock {
            $0.isPlaying = true
            $0.lastTickTimestamp = CACurrentMediaTime()
            $0.needsImmediateFrame = true
        }
        updateTimebase(rate: 1.0)
        updateIdleTimer()
        pipController?.invalidatePlaybackState()
        requestImmediateRedraw()
    }

    func pause(keepPiP: Bool = true) {
        cancelCountdown()
        isPlaying = false
        core.withLock {
            $0.isPlaying = false
            $0.needsImmediateFrame = true
        }
        updateTimebase(rate: 0.0)
        updateIdleTimer()
        pipController?.invalidatePlaybackState()
        requestImmediateRedraw()

        if !keepPiP {
            stopPiP()
        }
    }

    func resetToTop() {
        cancelCountdown()
        seek(toProgress: 0)
    }

    func seek(toProgress newProgress: Double) {
        let clamped = min(max(newProgress, 0), 1)
        core.withLock { s in
            s.scrollOffset = CGFloat(clamped) * s.maxScrollOffset
            s.targetVoiceOffset = nil
            s.lastPublishedProgress = clamped
            s.needsImmediateFrame = true
        }
        progress = clamped
        syncTimebaseToCurrentProgress()
        requestImmediateRedraw()
    }

    /// 相对跳转（单位：等效秒数，负数回退、正数前进）
    func skip(bySeconds seconds: Double) {
        let nextProgress: Double = core.withLock { s in
            let deltaPixels = CGFloat(seconds * s.settings.scrollSpeed)
            s.scrollOffset = min(max(s.scrollOffset + deltaPixels, 0), s.maxScrollOffset)
            s.targetVoiceOffset = nil
            s.needsImmediateFrame = true
            return s.maxScrollOffset > 0 ? Double(s.scrollOffset / s.maxScrollOffset) : 0
        }
        progress = nextProgress
        syncTimebaseToCurrentProgress()
        requestImmediateRedraw()
    }

    /// 语音跟随状态切换与目标进度更新
    func setVoiceFollowActive(_ active: Bool) {
        isVoiceFollowActive = active
        core.withLock {
            $0.isVoiceFollowActive = active
            if !active {
                $0.targetVoiceOffset = nil
            }
            $0.needsImmediateFrame = true
        }
        requestImmediateRedraw()
    }

    func applyVoiceFollowCharacterFraction(_ fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        let coreRef = self.core
        coreRef.renderQueue.async {
            let targetY = coreRef.renderer.scrollOffset(forCharacterFraction: CGFloat(clamped))
            coreRef.withLock { s in
                s.targetVoiceOffset = targetY
                s.needsImmediateFrame = true
            }
        }
    }

    // MARK: - Picture-in-Picture Control

    func togglePiP() {
        if isPiPActive {
            stopPiP()
        } else {
            startPiP()
        }
    }

    func startPiP() {
        statusMessage = nil
        attachToWindowIfNeeded()

        guard isPiPSupported else {
            statusMessage = "当前设备不支持画中画，请使用 iPhone 真机测试。"
            return
        }

        if !isVoiceFollowActive {
            _ = AudioSessionCoordinator.shared.configure(for: .pipFloating)
        }

        renderAndPushFrameSynchronously()

        guard let pipController else {
            statusMessage = "画中画控制器尚未就绪，请稍后重试。"
            return
        }

        if pipController.isPictureInPictureActive {
            return
        }

        if pipController.isPictureInPicturePossible {
            pipController.startPictureInPicture()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                guard let self, let ctrl = self.pipController else { return }
                if ctrl.isPictureInPicturePossible {
                    ctrl.startPictureInPicture()
                } else {
                    self.statusMessage = "画中画暂未就绪：请确认 iPhone「设置 > 通用 > 画中画」已开启，并使用真机运行。"
                }
            }
        }
    }

    func stopPiP() {
        pipController?.stopPictureInPicture()
    }

    // MARK: - Background-Safe Render Loop

    private func startRenderLoop() {
        let coreRef = self.core
        let timer = DispatchSource.makeTimerSource(queue: coreRef.renderQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(4))
        timer.setEventHandler { [weak self] in
            Self.renderTick(core: coreRef, owner: self)
        }
        renderTimer = timer
        timer.resume()
    }

    private func requestImmediateRedraw() {
        let coreRef = self.core
        coreRef.withLock { $0.needsImmediateFrame = true }
        coreRef.renderQueue.async {
            coreRef.renderSingleFrame(now: CACurrentMediaTime())
        }
    }

    private func renderAndPushFrameSynchronously() {
        let coreRef = self.core
        coreRef.renderQueue.sync {
            coreRef.renderSingleFrame(now: CACurrentMediaTime())
        }
    }

    private nonisolated static func renderTick(core: PiPRenderCore, owner: PiPTeleprompterEngine?) {
        let now = CACurrentMediaTime()

        let decision: (shouldRender: Bool, reachedEnd: Bool, publishedProgress: Double?) = core.withLock { s in
            let dt = min(max(now - s.lastTickTimestamp, 0), 0.1)
            s.lastTickTimestamp = now

            var reachedEnd = false

            if s.isVoiceFollowActive, let targetY = s.targetVoiceOffset {
                let smoothing = CGFloat(min(max(s.settings.voiceFollowSensitivity, 0.25), 1.0))
                let factor = min(1.0, CGFloat(dt) * (3.5 + smoothing * 7.0))
                let delta = targetY - s.scrollOffset
                if abs(delta) > 0.4 {
                    s.scrollOffset = min(max(s.scrollOffset + delta * factor, 0), s.maxScrollOffset)
                    s.needsImmediateFrame = true
                }
            } else if s.isPlaying && s.countdownRemaining == 0 {
                let next = s.scrollOffset + CGFloat(s.settings.scrollSpeed * dt)
                if next >= s.maxScrollOffset {
                    s.scrollOffset = s.maxScrollOffset
                    s.isPlaying = false
                    reachedEnd = true
                } else {
                    s.scrollOffset = next
                }
                s.needsImmediateFrame = true
            }

            let needsPiPHeartbeat = s.isPiPActive && (now - s.lastStaticRenderTimestamp >= 0.9)
            let shouldRender = s.needsImmediateFrame || needsPiPHeartbeat

            let currentProgress = s.maxScrollOffset > 0 ? Double(s.scrollOffset / s.maxScrollOffset) : 0
            let progressChanged = abs(currentProgress - s.lastPublishedProgress) >= 0.002 || reachedEnd
            if progressChanged {
                s.lastPublishedProgress = currentProgress
            }

            return (shouldRender, reachedEnd, progressChanged ? currentProgress : nil)
        }

        if decision.shouldRender {
            core.renderSingleFrame(now: now)
        }

        if decision.reachedEnd || decision.publishedProgress != nil {
            Task { @MainActor [weak owner] in
                guard let owner else { return }
                if let p = decision.publishedProgress {
                    owner.progress = p
                }
                if decision.reachedEnd {
                    owner.isPlaying = false
                    owner.updateTimebase(rate: 0)
                    owner.updateIdleTimer()
                    owner.pipController?.invalidatePlaybackState()
                }
            }
        }
    }

    // MARK: - Helpers

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        if countdownRemaining != 0 {
            countdownRemaining = 0
            core.withLock {
                $0.countdownRemaining = 0
                $0.needsImmediateFrame = true
            }
        }
    }

    private func updateIdleTimer() {
        let keepAwake = core.withLock { $0.settings.keepScreenAwake }
        UIApplication.shared.isIdleTimerDisabled = keepAwake && (isPlaying || isPiPActive)
    }

    private func updateTimebase(rate: Float64) {
        guard let controlTimebase else { return }
        syncTimebaseToCurrentProgress()
        CMTimebaseSetRate(controlTimebase, rate: rate)
    }

    private func syncTimebaseToCurrentProgress() {
        guard let controlTimebase else { return }
        let currentSeconds: Double = core.withLock { s in
            let speed = max(s.settings.scrollSpeed, 10)
            return Double(s.scrollOffset) / speed
        }
        CMTimebaseSetTime(controlTimebase, time: CMTime(seconds: currentSeconds, preferredTimescale: 600))
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

extension PiPTeleprompterEngine: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        Task { @MainActor in
            if playing {
                self.playImmediately()
            } else {
                self.pause(keepPiP: true)
            }
        }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        let total = core.estimatedTotalPlaybackSeconds()
        return CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: total, preferredTimescale: 600)
        )
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        core.withLock { !$0.isPlaying }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        let coreRef = self.core
        coreRef.renderQueue.async {
            coreRef.renderSingleFrame(now: CACurrentMediaTime())
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        let rawSeconds = CMTimeGetSeconds(skipInterval)
        let direction: Double = rawSeconds < 0 ? -1.0 : 1.0
        let configuredStep = core.withLock { $0.settings.pipSkipSeconds }
        let step = direction * max(1.5, configuredStep)

        Task { @MainActor in
            self.skip(bySeconds: step)
            completionHandler()
        }
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PiPTeleprompterEngine: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor in
            self.statusMessage = nil
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor in
            self.isPiPActive = true
            self.core.withLock {
                $0.isPiPActive = true
                $0.needsImmediateFrame = true
            }
            self.updateIdleTimer()
            self.requestImmediateRedraw()
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor in
            self.isPiPActive = false
            self.core.withLock { $0.isPiPActive = false }
            self.statusMessage = "画中画启动失败：\(error.localizedDescription)"
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor in
            self.isPiPActive = false
            self.core.withLock { $0.isPiPActive = false }
            self.updateIdleTimer()
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        Task { @MainActor in
            completionHandler(true)
        }
    }
}
