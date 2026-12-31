import AVFoundation
import Foundation
import Photos
import SwiftUI
import UIKit

/// 独立的相机底层管线封装（所有 AVCaptureSession 变更均串行执行在 sessionQueue，满足严格并发隔离要求）
private final class CameraCapturePipeline: @unchecked Sendable {
    let session = AVCaptureSession()
    let sessionQueue = DispatchQueue(label: "com.luminaprompter.camera.session")
    let movieOutput = AVCaptureMovieFileOutput()

    var videoInput: AVCaptureDeviceInput?
    var audioInput: AVCaptureDeviceInput?
    var isConfigured: Bool = false

    func configureIfNeeded(position: AVCaptureDevice.Position, resolution: CameraResolutionPreset) {
        guard !isConfigured else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        applyResolutionPreset(resolution)

        if let videoDevice = bestCameraDevice(for: position),
           let vInput = try? AVCaptureDeviceInput(device: videoDevice),
           session.canAddInput(vInput) {
            session.addInput(vInput)
            videoInput = vInput
        }

        if let audioDevice = AVCaptureDevice.default(for: .audio),
           let aInput = try? AVCaptureDeviceInput(device: audioDevice),
           session.canAddInput(aInput) {
            session.addInput(aInput)
            audioInput = aInput
        }

        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
            movieOutput.movieFragmentInterval = .invalid
        }

        applyVideoConnectionSettings()
        isConfigured = true
    }

    func switchCamera(to position: AVCaptureDevice.Position) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if let existing = videoInput {
            session.removeInput(existing)
        }
        if let device = bestCameraDevice(for: position),
           let newInput = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(newInput) {
            session.addInput(newInput)
            videoInput = newInput
        }
        applyVideoConnectionSettings()
    }

    func applyResolutionPreset(_ preset: CameraResolutionPreset) {
        switch preset {
        case .uhd4K:
            if session.canSetSessionPreset(.hd4K3840x2160) {
                session.sessionPreset = .hd4K3840x2160
            } else if session.canSetSessionPreset(.hd1920x1080) {
                session.sessionPreset = .hd1920x1080
            }
        case .hd1080p:
            if session.canSetSessionPreset(.hd1920x1080) {
                session.sessionPreset = .hd1920x1080
            } else {
                session.sessionPreset = .high
            }
        }
    }

    func applyVideoConnectionSettings() {
        guard let connection = movieOutput.connection(with: .video) else { return }
        if connection.isVideoMirroringSupported {
            connection.isVideoMirrored = (videoInput?.device.position == .front)
        }
        if connection.isVideoStabilizationSupported {
            connection.preferredVideoStabilizationMode = .auto
        }
    }

    private func bestCameraDevice(for position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
            ?? AVCaptureDevice.default(for: .video)
    }
}

/// 内置摄像头提词录制服务：
/// 支持前后镜头切换、1080P/4K 分辨率切换、补光灯开关、录制计时及自动保存到系统相册。
@MainActor
final class CameraRecorderService: NSObject, ObservableObject {
    @Published private(set) var isSessionRunning: Bool = false
    @Published private(set) var isRecording: Bool = false
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .front
    @Published private(set) var resolution: CameraResolutionPreset = .hd1080p
    @Published private(set) var isTorchOn: Bool = false
    @Published private(set) var recordingDuration: TimeInterval = 0
    @Published private(set) var permissionDenied: Bool = false
    @Published var statusToast: String?
    @Published var errorMessage: String?

    nonisolated private let pipeline = CameraCapturePipeline()

    var session: AVCaptureSession {
        pipeline.session
    }

    private var durationTimer: Timer?
    private var recordingStartDate: Date?

    var formattedDuration: String {
        let total = Int(recordingDuration)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func prepareAndStart(resolution: CameraResolutionPreset) async {
        self.resolution = resolution
        errorMessage = nil

        let cameraGranted = await requestCameraPermission()
        guard cameraGranted else {
            permissionDenied = true
            errorMessage = "未获得摄像头权限，请在 iPhone「设置 > 灵光提词器」允许访问相机。"
            return
        }
        permissionDenied = false

        _ = await requestMicrophonePermission()
        _ = AudioSessionCoordinator.shared.configure(for: .cameraRecording)

        let targetPosition = self.cameraPosition
        let targetResolution = self.resolution
        let pipe = self.pipeline

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pipe.sessionQueue.async {
                pipe.configureIfNeeded(position: targetPosition, resolution: targetResolution)
                if !pipe.session.isRunning {
                    pipe.session.startRunning()
                }
                let running = pipe.session.isRunning
                Task { @MainActor [weak self] in
                    self?.isSessionRunning = running
                    continuation.resume()
                }
            }
        }
    }

    func stopSession() {
        if isRecording {
            stopRecording()
        }
        let pipe = self.pipeline
        pipe.sessionQueue.async {
            if pipe.session.isRunning {
                pipe.session.stopRunning()
            }
            Task { @MainActor [weak self] in
                self?.isSessionRunning = false
                self?.isTorchOn = false
            }
        }
    }

    func switchCamera() {
        guard !isRecording else { return }
        let nextPosition: AVCaptureDevice.Position = (cameraPosition == .front) ? .back : .front
        cameraPosition = nextPosition
        isTorchOn = false

        let pipe = self.pipeline
        pipe.sessionQueue.async {
            pipe.switchCamera(to: nextPosition)
        }
    }

    func setResolution(_ preset: CameraResolutionPreset) {
        guard !isRecording, preset != resolution else { return }
        resolution = preset
        let pipe = self.pipeline
        pipe.sessionQueue.async {
            pipe.session.beginConfiguration()
            pipe.applyResolutionPreset(preset)
            pipe.session.commitConfiguration()
        }
    }

    func toggleTorch() {
        guard cameraPosition == .back else { return }
        let targetState = !isTorchOn
        let pipe = self.pipeline
        pipe.sessionQueue.async { [weak self] in
            guard let device = pipe.videoInput?.device, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = targetState ? .on : .off
                device.unlockForConfiguration()
                Task { @MainActor in
                    self?.isTorchOn = targetState
                }
            } catch {
                Task { @MainActor in
                    self?.errorMessage = "闪光灯切换失败：\(error.localizedDescription)"
                }
            }
        }
    }

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    func startRecording() {
        guard !isRecording else { return }
        errorMessage = nil
        statusToast = nil

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaPrompter_\(Int(Date().timeIntervalSince1970)).mov")
        try? FileManager.default.removeItem(at: tempURL)

        let pipe = self.pipeline
        pipe.sessionQueue.async { [weak self] in
            guard let self, pipe.session.isRunning else { return }
            pipe.applyVideoConnectionSettings()
            pipe.movieOutput.startRecording(to: tempURL, recordingDelegate: self)
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        let pipe = self.pipeline
        pipe.sessionQueue.async {
            pipe.movieOutput.stopRecording()
        }
    }

    private func startDurationTimer() {
        recordingStartDate = Date()
        recordingDuration = 0
        durationTimer?.invalidate()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let start = self.recordingStartDate else { return }
                self.recordingDuration = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
    }

    private func saveVideoToPhotos(url: URL) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            errorMessage = "视频已录制，但未获得相册写入权限，请在系统设置中允许访问照片。"
            return
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            try? FileManager.default.removeItem(at: url)
            statusToast = "录制完成，视频已保存至系统相册"
        } catch {
            errorMessage = "保存相册失败：\(error.localizedDescription)"
        }
    }

    private func requestCameraPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        } else {
            return await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }
}

// MARK: - AVCaptureFileOutputRecordingDelegate

extension CameraRecorderService: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        Task { @MainActor in
            self.isRecording = true
            self.startDurationTimer()
        }
    }

    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        Task { @MainActor in
            self.isRecording = false
            self.stopDurationTimer()

            if let error {
                self.errorMessage = "录制中断：\(error.localizedDescription)"
                try? FileManager.default.removeItem(at: outputFileURL)
                return
            }

            await self.saveVideoToPhotos(url: outputFileURL)
        }
    }
}

// MARK: - SwiftUI Camera Preview View

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewContainerView {
        let view = CameraPreviewContainerView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: CameraPreviewContainerView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
    }
}

final class CameraPreviewContainerView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }
}
