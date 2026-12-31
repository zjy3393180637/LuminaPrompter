import SwiftUI
import UIKit

enum PrompterTheme: String, Codable, CaseIterable, Identifiable {
    case obsidian = "暗夜演播"
    case pureOLED = "纯黑高对比"
    case amberGlow = "暖金护眼"
    case mintFocus = "青绿高辨识"
    case crispLight = "极简亮色"

    var id: String { rawValue }

    var backgroundUIColor: UIColor {
        switch self {
        case .obsidian:  return UIColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
        case .pureOLED:  return UIColor.black
        case .amberGlow: return UIColor(red: 0.09, green: 0.07, blue: 0.05, alpha: 1.0)
        case .mintFocus: return UIColor(red: 0.05, green: 0.10, blue: 0.09, alpha: 1.0)
        case .crispLight: return UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
        }
    }

    var textUIColor: UIColor {
        switch self {
        case .obsidian:   return UIColor.white
        case .pureOLED:   return UIColor(red: 1.0, green: 0.98, blue: 0.92, alpha: 1.0)
        case .amberGlow:  return UIColor(red: 1.0, green: 0.85, blue: 0.48, alpha: 1.0)
        case .mintFocus:  return UIColor(red: 0.56, green: 0.98, blue: 0.78, alpha: 1.0)
        case .crispLight: return UIColor(red: 0.09, green: 0.10, blue: 0.13, alpha: 1.0)
        }
    }

    var accentUIColor: UIColor {
        switch self {
        case .obsidian:   return UIColor(red: 0.96, green: 0.69, blue: 0.26, alpha: 1.0)
        case .pureOLED:   return UIColor(red: 0.32, green: 0.76, blue: 1.0, alpha: 1.0)
        case .amberGlow:  return UIColor(red: 1.0, green: 0.62, blue: 0.22, alpha: 1.0)
        case .mintFocus:  return UIColor(red: 0.22, green: 0.92, blue: 0.62, alpha: 1.0)
        case .crispLight: return UIColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0)
        }
    }

    var backgroundColor: Color { Color(uiColor: backgroundUIColor) }
    var textColor: Color { Color(uiColor: textUIColor) }
    var accentColor: Color { Color(uiColor: accentUIColor) }
}

enum PiPAspectPreset: String, Codable, CaseIterable, Identifiable {
    case ultraWideBanner = "窄条悬浮 (16:7)"
    case widescreen = "经典横屏 (16:9)"
    case compactCard = "紧凑方卡 (4:3)"
    case tallReading = "竖版多行 (3:4)"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .ultraWideBanner: return "16:7 窄条"
        case .widescreen: return "16:9 横屏"
        case .compactCard: return "4:3 紧凑"
        case .tallReading: return "3:4 竖版"
        }
    }

    /// 渲染帧的像素尺寸（均为 16 的倍数以契合硬件编解码器对齐要求）
    var renderSize: CGSize {
        switch self {
        case .ultraWideBanner: return CGSize(width: 960, height: 416)
        case .widescreen:      return CGSize(width: 960, height: 544)
        case .compactCard:     return CGSize(width: 896, height: 672)
        case .tallReading:     return CGSize(width: 672, height: 896)
        }
    }

    var aspectRatio: CGFloat {
        renderSize.width / renderSize.height
    }
}

enum RemoteTriggerAction: String, Codable, CaseIterable, Identifiable {
    case togglePlayPause = "播放 / 暂停"
    case rewindLines = "回退 3 秒台词"
    case cycleSpeed = "循环切换语速"

    var id: String { rawValue }
}

enum CameraResolutionPreset: String, Codable, CaseIterable, Identifiable {
    case hd1080p = "1080P 高清"
    case uhd4K = "4K 超清"

    var id: String { rawValue }
}

enum SpeechLanguageOption: String, Codable, CaseIterable, Identifiable {
    case zhCN = "zh-CN"
    case zhTW = "zh-TW"
    case enUS = "en-US"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .zhCN: return "中文（普通话）"
        case .zhTW: return "中文（繁體）"
        case .enUS: return "English (US)"
        }
    }
}

struct PrompterSettings: Codable, Equatable {
    /// 滚动速度（逻辑像素/秒）
    var scrollSpeed: Double = 52
    /// 主界面字号
    var fontSize: Double = 34
    /// 行间距
    var lineSpacing: Double = 14
    /// 左右边距
    var horizontalPadding: Double = 24
    /// 配色主题
    var theme: PrompterTheme = .obsidian
    /// 提词窗背景不透明度（用于内置拍摄悬浮窗和全屏预览）
    var backgroundOpacity: Double = 0.80
    /// 水平镜像（适配分光镜提词器）
    var isMirroredHorizontally: Bool = false
    /// 垂直翻转
    var isMirroredVertically: Bool = false
    /// 显示阅读焦点参考线
    var showReadingGuide: Bool = true
    /// 焦点参考线垂直比例（0.18 - 0.65，默认靠近前置镜头上方三分之一处）
    var readingGuidePosition: Double = 0.34
    /// 开始前倒计时秒数（0 / 3 / 5 / 10）
    var countdownSeconds: Int = 3
    /// 画中画画幅比例
    var pipAspectPreset: PiPAspectPreset = .ultraWideBanner
    /// 画中画内字号缩放系数
    var pipFontScale: Double = 1.05
    /// 返回桌面或切换至相机时自动弹出画中画
    var autoStartPiPOnBackground: Bool = true
    /// 画中画快退/快进按钮每次跳转的等效秒数
    var pipSkipSeconds: Double = 4.0
    /// 提词时保持屏幕常亮
    var keepScreenAwake: Bool = true
    /// 语音跟随识别语言
    var speechLanguage: SpeechLanguageOption = .zhCN
    /// 语音跟随平滑灵敏度（0.3 - 1.0）
    var voiceFollowSensitivity: Double = 0.68
    /// 是否启用蓝牙自拍杆/音量键遥控
    var volumeButtonRemoteEnabled: Bool = false
    /// 音量键自拍杆触发动作
    var volumeButtonAction: RemoteTriggerAction = .togglePlayPause
    /// 内置相机悬浮提词框高度占比
    var cameraOverlayHeightRatio: Double = 0.34
    /// 内置相机默认分辨率
    var cameraResolution: CameraResolutionPreset = .hd1080p

    var speedMultiplierText: String {
        String(format: "%.1fx", scrollSpeed / 52.0)
    }
}
