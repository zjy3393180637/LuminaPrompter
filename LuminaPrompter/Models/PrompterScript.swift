import Foundation

enum ScriptCategory: String, Codable, CaseIterable, Identifiable {
    case shortVideo = "短视频口播"
    case livestream = "直播脚本"
    case presentation = "演讲汇报"
    case course = "课程录制"
    case general = "通用文稿"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .shortVideo: return "video.fill"
        case .livestream: return "dot.radiowaves.left.and.right"
        case .presentation: return "person.wave.2.fill"
        case .course: return "graduationcap.fill"
        case .general: return "doc.text.fill"
        }
    }
}

struct PrompterScript: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var content: String
    var category: ScriptCategory
    var isPinned: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        content: String,
        category: ScriptCategory = .shortVideo,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.category = category
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 统计有效朗读单元数（中文按字计、英文按词计）
    var spokenUnitCount: Int {
        var cjkCount = 0
        var inLatinWord = false
        var latinWordCount = 0

        for scalar in content.unicodeScalars {
            let v = scalar.value
            let isCJK = (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v)

            if isCJK {
                cjkCount += 1
                if inLatinWord {
                    inLatinWord = false
                }
            } else if CharacterSet.alphanumerics.contains(scalar) {
                if !inLatinWord {
                    latinWordCount += 1
                    inLatinWord = true
                }
            } else {
                inLatinWord = false
            }
        }
        return cjkCount + latinWordCount
    }

    var characterCount: Int {
        content.filter { !$0.isWhitespace && !$0.isNewline }.count
    }

    /// 按自然口播语速（默认约 210 字/分钟）估算时长（秒）
    func estimatedDurationSeconds(unitsPerMinute: Double = 210) -> Int {
        let count = max(spokenUnitCount, 0)
        guard count > 0, unitsPerMinute > 0 else { return 0 }
        return max(1, Int(ceil(Double(count) / unitsPerMinute * 60.0)))
    }

    var formattedEstimatedDuration: String {
        let total = estimatedDurationSeconds()
        let minutes = total / 60
        let seconds = total % 60
        if minutes > 0 {
            return String(format: "%d分%02d秒", minutes, seconds)
        } else {
            return "\(seconds)秒"
        }
    }

    var previewSnippet: String {
        let cleaned = content
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            return "暂无正文内容，点击开始编辑..."
        }
        return String(cleaned.prefix(72))
    }

    static let sampleScripts: [PrompterScript] = [
        PrompterScript(
            title: "短视频口播示例 · iPhone 悬浮提词",
            content: """
            大家好，欢迎来到今天的分享！

            很多人在用 iPhone 拍口播视频时，最头疼的就是忘词、卡壳，或者低头看稿子导致眼神飘忽，看起来不够自然。

            今天给大家演示一套超好用的提词工作流：开启画中画悬浮模式后，直接切回 iPhone 原生相机、抖音或者剪映开拍，把悬浮提词窗拖到前置镜头正下方。

            这样你一边自然地看着镜头，一边顺着高亮参考线朗读，不仅一条过不 NG，还能随时点击悬浮窗里的暂停和回退按钮，或者直接开启语音跟随，你说多快，台词就走多快。

            如果你觉得这个技巧实用，记得点赞收藏，我们下期视频见！
            """,
            category: .shortVideo,
            isPinned: true
        ),
        PrompterScript(
            title: "产品发布会 / 演示介绍模板",
            content: """
            各位朋友大家好，很高兴今天由我来介绍这款全新的智能工作流工具。

            过去一年里，我们访谈了超过两百位内容创作者，发现大家把将近一半的拍摄时间都花在了反复背词和重录上。

            因此我们打造了三大核心能力：第一，系统级画中画悬浮提词，不挑拍摄软件，随时随地贴近镜头阅读；第二，内置语音智能跟随，自动匹配你的语速和停顿；第三，支持蓝牙自拍杆和外接键盘控制，一个人也能轻松完成专业级录制。

            接下来，让我们一起进入实际演示环节。
            """,
            category: .presentation,
            isPinned: false
        ),
        PrompterScript(
            title: "直播开场与福利播报话术",
            content: """
            欢迎刚进入直播间的家人们！新来的朋友左上角点个关注，今天给大家准备了三波超值福利。

            第一波福利马上在三分钟后上架，平时日常价一百九十九，今天直播间专属补贴只要九十九，而且顺丰包邮带运费险。

            大家有什么想了解的尺码、颜色或者使用场景，直接打在公屏上，主播看到都会一一回复。

            准备好了吗？倒数三、二、一，一号链接上车！
            """,
            category: .livestream,
            isPinned: false
        )
    ]
}
