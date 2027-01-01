import AVFoundation
import Combine
import Foundation
import Speech

/// 模糊台词匹配器：将语音识别实时流与文稿正文进行局部前向窗口匹配，精准输出归一化朗读进度（0...1）
final class ScriptSpeechMatcher {
    private var normalizedChars: [Character] = []
    private var originalIndexMap: [Int] = []
    private var originalLength: Int = 1
    private(set) var currentNormalizedIndex: Int = 0

    func load(scriptText: String) {
        originalLength = max(1, (scriptText as NSString).length)
        normalizedChars.removeAll(keepingCapacity: true)
        originalIndexMap.removeAll(keepingCapacity: true)

        var utf16Offset = 0
        for ch in scriptText {
            let len = ch.utf16.count
            if Self.isMatchableCharacter(ch) {
                normalizedChars.append(Character(String(ch).lowercased()))
                originalIndexMap.append(utf16Offset)
            }
            utf16Offset += len
        }
        currentNormalizedIndex = 0
    }

    func syncManualProgress(_ fraction: Double) {
        guard !normalizedChars.isEmpty else {
            currentNormalizedIndex = 0
            return
        }
        let clamped = min(max(fraction, 0), 1)
        currentNormalizedIndex = Int(round(clamped * Double(normalizedChars.count - 1)))
    }

    /// 根据最新识别文本返回匹配后的文稿进度（若未命中置信阈值则返回 nil）
    func match(transcript: String) -> Double? {
        guard !normalizedChars.isEmpty else { return nil }

        let spoken = transcript.compactMap { ch -> Character? in
            Self.isMatchableCharacter(ch) ? Character(String(ch).lowercased()) : nil
        }
        guard spoken.count >= 2 else { return nil }

        // 截取最近朗读的 4~10 个有效字符作为局部锚点
        let tailLength = min(10, spoken.count)
        let tail = Array(spoken.suffix(tailLength))

        let windowStart = max(0, currentNormalizedIndex - 4)
        let windowEnd = min(normalizedChars.count - 1, currentNormalizedIndex + 60)
        guard windowStart <= windowEnd else { return nil }

        var bestScore: Double = 0
        var bestEndIndex: Int = currentNormalizedIndex

        for candidateEnd in windowStart...windowEnd {
            let spanLength = min(tail.count + 3, candidateEnd - windowStart + 1)
            let spanStart = max(windowStart, candidateEnd - spanLength + 1)
            let candidateSlice = normalizedChars[spanStart...candidateEnd]

            let overlap = orderedOverlapCount(needle: tail, haystack: candidateSlice)
            guard overlap >= min(2, tail.count) else { continue }

            let matchRatio = Double(overlap) / Double(tail.count)
            // 对过远跳跃施加轻微惩罚，避免文稿中重复词语引起误跳
            let jumpDistance = max(0, candidateEnd - currentNormalizedIndex)
            let distancePenalty = Double(jumpDistance) * 0.008
            let score = matchRatio - distancePenalty

            if score > bestScore {
                bestScore = score
                bestEndIndex = candidateEnd
            }
        }

        let requiredThreshold: Double = tail.count <= 3 ? 0.62 : 0.48
        guard bestScore >= requiredThreshold, bestEndIndex >= currentNormalizedIndex else {
            return nil
        }

        currentNormalizedIndex = bestEndIndex
        let origIdx = originalIndexMap[bestEndIndex]
        return min(max(Double(origIdx) / Double(originalLength), 0), 1)
    }

    private func orderedOverlapCount(needle: [Character], haystack: ArraySlice<Character>) -> Int {
        var matched = 0
        var searchIdx = haystack.startIndex
        for ch in needle {
            while searchIdx < haystack.endIndex {
                if haystack[searchIdx] == ch {
                    matched += 1
                    searchIdx = haystack.index(after: searchIdx)
                    break
                }
                searchIdx = haystack.index(after: searchIdx)
            }
            if searchIdx >= haystack.endIndex {
                break
            }
        }
        return matched
    }

    private static func isMatchableCharacter(_ ch: Character) -> Bool {
        for scalar in ch.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || CharacterSet.alphanumerics.contains(scalar) {
                return true
            }
        }
        return false
    }
}

/// 实时语音跟随提词服务（基于 Apple Speech Framework + AVAudioEngine）
/// 自动处理 iOS 60 秒单次识别上限，支持中英文持续无缝跟随朗读滚动。
@MainActor
final class SpeechFollowService: ObservableObject {
    @Published private(set) var isListening: Bool = false
    @Published private(set) var lastRecognizedSnippet: String = ""
    @Published var errorMessage: String?

    var onMatchedProgress: ((Double) -> Void)?

    private let matcher = ScriptSpeechMatcher()
    private let audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var renewalTask: Task<Void, Never>?

    private var activeLanguage: SpeechLanguageOption = .zhCN
    private var isStoppingIntentionally: Bool = false

    func loadScript(_ text: String, currentProgress: Double) {
        matcher.load(scriptText: text)
        matcher.syncManualProgress(currentProgress)
    }

    func syncManualProgress(_ fraction: Double) {
        matcher.syncManualProgress(fraction)
    }

    func toggle(scriptText: String, currentProgress: Double, language: SpeechLanguageOption) {
        if isListening {
            stop()
        } else {
            Task {
                await start(scriptText: scriptText, currentProgress: currentProgress, language: language)
            }
        }
    }

    func start(scriptText: String, currentProgress: Double, language: SpeechLanguageOption) async {
        errorMessage = nil
        activeLanguage = language
        matcher.load(scriptText: scriptText)
        matcher.syncManualProgress(currentProgress)

        let speechAuthorized = await requestSpeechAuthorization()
        guard speechAuthorized else {
            errorMessage = "未获得语音识别权限，请在 iPhone「设置 > 谨言提词器」开启语音识别。"
            return
        }

        let micAuthorized = await requestMicrophoneAuthorization()
        guard micAuthorized else {
            errorMessage = "未获得麦克风权限，请在 iPhone「设置 > 谨言提词器」允许访问麦克风。"
            return
        }

        beginRecognitionSession()
    }

    func stop() {
        isStoppingIntentionally = true
        renewalTask?.cancel()
        renewalTask = nil

        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)

        isListening = false
        lastRecognizedSnippet = ""
        isStoppingIntentionally = false

        // 退出语音跟随后恢复画中画标准音频会话
        _ = AudioSessionCoordinator.shared.configure(for: .pipFloating)
    }

    private func beginRecognitionSession() {
        isStoppingIntentionally = false
        cleanupCurrentTaskOnly()

        guard AudioSessionCoordinator.shared.configure(for: .voiceFollow) else {
            errorMessage = "音频会话初始化失败，请确认没有被其他通话或录音独占。"
            return
        }

        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: activeLanguage.rawValue))
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "当前语言的语音识别服务暂不可用，请检查网络或切换系统语音包。"
            return
        }
        self.speechRecognizer = recognizer

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        self.recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            errorMessage = "未能检测到可用麦克风输入通道。"
            return
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }

        do {
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            errorMessage = "启动音频采集失败：\(error.localizedDescription)"
            stop()
            return
        }

        isListening = true
        startSessionRenewalTimer()

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.isListening else { return }

                if let result {
                    let text = result.bestTranscription.formattedString
                    self.lastRecognizedSnippet = String(text.suffix(18))
                    if let matchedFraction = self.matcher.match(transcript: text) {
                        self.onMatchedProgress?(matchedFraction)
                    }
                    if result.isFinal && !self.isStoppingIntentionally {
                        self.restartSessionSeamlessly()
                    }
                }

                if let error, !self.isStoppingIntentionally {
                    let nsError = error as NSError
                    // 忽略常规重启取消码 216 / 203
                    if nsError.code != 216 && nsError.code != 203 {
                        self.restartSessionSeamlessly()
                    }
                }
            }
        }
    }

    private func startSessionRenewalTimer() {
        renewalTask?.cancel()
        // Apple Speech 单次任务约 60 秒超时，50 秒自动无缝续接并保留当前朗读位置
        renewalTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 50_000_000_000)
            guard !Task.isCancelled else { return }
            self?.restartSessionSeamlessly()
        }
    }

    private func restartSessionSeamlessly() {
        guard isListening else { return }
        beginRecognitionSession()
    }

    private func cleanupCurrentTaskOnly() {
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
    }

    private func requestSpeechAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private func requestMicrophoneAuthorization() async -> Bool {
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
