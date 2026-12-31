import CoreGraphics
import CoreMedia
import CoreText
import CoreVideo
import Foundation
import UIKit

/// 高性能后台安全离屏帧渲染器：
/// 使用 CoreText 预排版缓存 + CVPixelBufferPool，在后台以极低 CPU 开销稳定输出 30fps 画中画视频帧。
final class PiPFrameRenderer {
    struct RenderConfiguration: Equatable {
        var text: String
        var renderSize: CGSize
        var fontSize: CGFloat
        var lineSpacing: CGFloat
        var horizontalPadding: CGFloat
        var theme: PrompterTheme
        var showReadingGuide: Bool
        var readingGuidePosition: CGFloat
        var isMirroredHorizontally: Bool
        var isMirroredVertically: Bool
    }

    struct FrameOverlayState {
        var scrollOffset: CGFloat
        var progress: CGFloat
        var isPlaying: Bool
        var countdownRemaining: Int
        var isVoiceFollowActive: Bool
        var speedMultiplierText: String
    }

    private struct LayoutLine {
        let ctLine: CTLine
        /// 相对于第一行基线的向下累计偏移量（第 0 行为 0）
        let relativeBaselineY: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
        let lineHeight: CGFloat
        let charLocation: Int
        let charLength: Int
    }

    private var cachedLayoutKey: LayoutKey?
    private var cachedLines: [LayoutLine] = []
    private(set) var maxScrollOffset: CGFloat = 1.0
    private(set) var totalTextLength: Int = 0

    private var pixelBufferPool: CVPixelBufferPool?
    private var poolSize: CGSize = .zero
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    private struct LayoutKey: Equatable {
        let text: String
        let width: Int
        let fontSize: CGFloat
        let lineSpacing: CGFloat
        let horizontalPadding: CGFloat
        let theme: PrompterTheme
    }

    /// 提前更新文本排版并计算最大滚动距离
    func prepareLayout(for config: RenderConfiguration) {
        let width = max(320, Int(config.renderSize.width))
        let key = LayoutKey(
            text: config.text,
            width: width,
            fontSize: config.fontSize,
            lineSpacing: config.lineSpacing,
            horizontalPadding: config.horizontalPadding,
            theme: config.theme
        )

        guard key != cachedLayoutKey else { return }
        cachedLayoutKey = key

        let displayText = config.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "请在灵光提词器中选择或新建文稿后开启画中画悬浮提词。"
            : config.text

        totalTextLength = (displayText as NSString).length

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left
        paragraphStyle.lineSpacing = config.lineSpacing
        paragraphStyle.lineBreakMode = .byWordWrapping

        let font = UIFont.systemFont(ofSize: config.fontSize, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: config.theme.textUIColor,
            .paragraphStyle: paragraphStyle
        ]

        let attributed = NSAttributedString(string: displayText, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)

        let inset = min(max(config.horizontalPadding, 16), CGFloat(width) * 0.25)
        let textColumnWidth = max(120, CGFloat(width) - inset * 2)
        let virtualHeight: CGFloat = 200_000
        let framePath = CGPath(
            rect: CGRect(x: 0, y: 0, width: textColumnWidth, height: virtualHeight),
            transform: nil
        )

        let ctFrame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), framePath, nil)
        let rawLines = (CTFrameGetLines(ctFrame) as? [CTLine]) ?? []
        var origins = Array(repeating: CGPoint.zero, count: rawLines.count)
        CTFrameGetLineOrigins(ctFrame, CFRangeMake(0, 0), &origins)

        var builtLines: [LayoutLine] = []
        builtLines.reserveCapacity(rawLines.count)

        let firstBaselineTopDownY: CGFloat = rawLines.isEmpty ? 0 : (virtualHeight - origins[0].y)

        for idx in 0..<rawLines.count {
            let ctLine = rawLines[idx]
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading)

            let topDownBaselineY = virtualHeight - origins[idx].y
            let relativeY = topDownBaselineY - firstBaselineTopDownY
            let range = CTLineGetStringRange(ctLine)

            builtLines.append(
                LayoutLine(
                    ctLine: ctLine,
                    relativeBaselineY: relativeY,
                    ascent: ascent,
                    descent: descent,
                    lineHeight: ascent + descent + max(leading, config.lineSpacing),
                    charLocation: range.location,
                    charLength: range.length
                )
            )
        }

        cachedLines = builtLines
        if let last = builtLines.last {
            maxScrollOffset = max(1.0, last.relativeBaselineY + last.descent + config.fontSize * 0.8)
        } else {
            maxScrollOffset = 1.0
        }
    }

    /// 根据归一化朗读进度（0...1，例如语音跟随匹配结果）映射为精确像素偏移量
    func scrollOffset(forCharacterFraction fraction: CGFloat) -> CGFloat {
        let clamped = min(max(fraction, 0), 1)
        guard !cachedLines.isEmpty, totalTextLength > 0 else {
            return clamped * maxScrollOffset
        }

        let targetChar = Int(round(clamped * CGFloat(totalTextLength)))
        for line in cachedLines {
            if targetChar <= line.charLocation + max(line.charLength, 1) {
                let inLineRatio: CGFloat
                if line.charLength > 0 {
                    inLineRatio = CGFloat(max(0, targetChar - line.charLocation)) / CGFloat(line.charLength)
                } else {
                    inLineRatio = 0
                }
                let offset = line.relativeBaselineY + inLineRatio * line.lineHeight * 0.35
                return min(max(offset, 0), maxScrollOffset)
            }
        }
        return maxScrollOffset
    }

    /// 渲染单帧并封装为可立即显示的 CMSampleBuffer
    func renderSampleBuffer(
        config: RenderConfiguration,
        overlay: FrameOverlayState,
        presentationTime: CMTime
    ) -> CMSampleBuffer? {
        prepareLayout(for: config)

        let width = max(320, Int(config.renderSize.width))
        let height = max(240, Int(config.renderSize.height))
        ensurePixelBufferPool(width: width, height: height)

        guard let pool = pixelBufferPool else { return nil }
        var pixelBufferOut: CVPixelBuffer?
        let createStatus = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBufferOut)
        guard createStatus == kCVReturnSuccess, let pixelBuffer = pixelBufferOut else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        drawFrame(in: ctx, width: width, height: height, config: config, overlay: overlay)

        return makeSampleBuffer(from: pixelBuffer, presentationTime: presentationTime)
    }

    // MARK: - CoreGraphics Drawing

    private func drawFrame(
        in ctx: CGContext,
        width: Int,
        height: Int,
        config: RenderConfiguration,
        overlay: FrameOverlayState
    ) {
        let w = CGFloat(width)
        let h = CGFloat(height)
        let bgColor = config.theme.backgroundUIColor
        let accentColor = config.theme.accentUIColor
        let guideTopDownY = h * min(max(config.readingGuidePosition, 0.18), 0.65)

        // 1. 背景填充
        ctx.setFillColor(bgColor.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // 2. 阅读焦点高亮带与两侧指示三角
        if config.showReadingGuide {
            let bandHeight = config.fontSize * 1.48
            let cgGuideCenterY = h - guideTopDownY
            let bandRect = CGRect(
                x: 0,
                y: cgGuideCenterY - bandHeight * 0.42,
                width: w,
                height: bandHeight
            )
            ctx.setFillColor(accentColor.withAlphaComponent(0.13).cgColor)
            ctx.fill(bandRect)

            // 细参考线
            ctx.setStrokeColor(accentColor.withAlphaComponent(0.42).cgColor)
            ctx.setLineWidth(1.5)
            ctx.move(to: CGPoint(x: 0, y: bandRect.minY))
            ctx.addLine(to: CGPoint(x: w, y: bandRect.minY))
            ctx.move(to: CGPoint(x: 0, y: bandRect.maxY))
            ctx.addLine(to: CGPoint(x: w, y: bandRect.maxY))
            ctx.strokePath()

            // 左侧与右侧焦点指针三角
            let markerSize: CGFloat = max(10, min(16, config.fontSize * 0.34))
            ctx.setFillColor(accentColor.cgColor)

            ctx.beginPath()
            ctx.move(to: CGPoint(x: 6, y: cgGuideCenterY + markerSize * 0.6))
            ctx.addLine(to: CGPoint(x: 6 + markerSize, y: cgGuideCenterY))
            ctx.addLine(to: CGPoint(x: 6, y: cgGuideCenterY - markerSize * 0.6))
            ctx.closePath()
            ctx.fillPath()

            ctx.beginPath()
            ctx.move(to: CGPoint(x: w - 6, y: cgGuideCenterY + markerSize * 0.6))
            ctx.addLine(to: CGPoint(x: w - 6 - markerSize, y: cgGuideCenterY))
            ctx.addLine(to: CGPoint(x: w - 6, y: cgGuideCenterY - markerSize * 0.6))
            ctx.closePath()
            ctx.fillPath()
        }

        // 3. 文本内容渲染（仅绘制可视区域内的 CoreText 行，支持水平/垂直镜像）
        ctx.saveGState()
        if config.isMirroredHorizontally {
            ctx.translateBy(x: w, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        if config.isMirroredVertically {
            ctx.translateBy(x: 0, y: h)
            ctx.scaleBy(x: 1, y: -1)
        }

        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldSmoothFonts(true)
        ctx.textMatrix = .identity

        let horizontalInset = min(max(config.horizontalPadding, 16), w * 0.25)

        for line in cachedLines {
            let screenTopDownY = guideTopDownY + line.relativeBaselineY - overlay.scrollOffset
            let lineTop = screenTopDownY - line.ascent
            let lineBottom = screenTopDownY + line.descent

            if lineBottom < -line.lineHeight || lineTop > h + line.lineHeight {
                continue
            }

            let cgBaselineY = h - screenTopDownY
            let isAlreadyRead = screenTopDownY < guideTopDownY - line.lineHeight * 0.65
            ctx.setAlpha(isAlreadyRead ? 0.44 : 1.0)
            ctx.textPosition = CGPoint(x: horizontalInset, y: cgBaselineY)
            CTLineDraw(line.ctLine, ctx)
        }

        ctx.restoreGState()

        // 4. 上下边缘柔和渐变遮罩（提升远距读稿舒适度）
        drawEdgeVignette(in: ctx, width: w, height: h, bgColor: bgColor)

        // 5. 顶部极细进度条
        let barHeight: CGFloat = 5
        ctx.setFillColor(accentColor.withAlphaComponent(0.18).cgColor)
        ctx.fill(CGRect(x: 0, y: h - barHeight, width: w, height: barHeight))
        let filledWidth = w * min(max(overlay.progress, 0), 1)
        ctx.setFillColor(accentColor.cgColor)
        ctx.fill(CGRect(x: 0, y: h - barHeight, width: filledWidth, height: barHeight))

        // 6. 状态角标（语音跟随 / 已暂停 / 语速）
        if overlay.countdownRemaining > 0 {
            drawCountdownOverlay(in: ctx, width: w, height: h, count: overlay.countdownRemaining, accent: accentColor)
        } else if overlay.isVoiceFollowActive {
            drawStatusBadge(
                in: ctx,
                text: "语音跟随中",
                width: w,
                height: h,
                badgeColor: UIColor(red: 0.16, green: 0.78, blue: 0.46, alpha: 0.88)
            )
        } else if !overlay.isPlaying {
            drawStatusBadge(
                in: ctx,
                text: "已暂停 · \(overlay.speedMultiplierText)",
                width: w,
                height: h,
                badgeColor: UIColor.black.withAlphaComponent(0.65)
            )
        }
    }

    private func drawEdgeVignette(in ctx: CGContext, width: CGFloat, height: CGFloat, bgColor: UIColor) {
        let fadeHeight = min(56, height * 0.16)
        let opaque = bgColor.withAlphaComponent(0.92).cgColor
        let clear = bgColor.withAlphaComponent(0.0).cgColor
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: [opaque, clear] as CFArray, locations: [0, 1]) else {
            return
        }

        // 顶部渐隐（CoreGraphics 中顶部是 y = height）
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: height - fadeHeight, width: width, height: fadeHeight))
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: height),
            end: CGPoint(x: 0, y: height - fadeHeight),
            options: []
        )
        ctx.restoreGState()

        // 底部渐隐（CoreGraphics 中底部是 y = 0）
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: width, height: fadeHeight))
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: 0, y: fadeHeight),
            options: []
        )
        ctx.restoreGState()
    }

    private func drawStatusBadge(
        in ctx: CGContext,
        text: String,
        width: CGFloat,
        height: CGFloat,
        badgeColor: UIColor
    ) {
        let font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: UIColor.white
            ]
        )
        let line = CTLineCreateWithAttributedString(attributed as CFAttributedString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let padH: CGFloat = 14
        let padV: CGFloat = 7
        let pillW = textWidth + padH * 2
        let pillH = ascent + descent + padV * 2
        let pillRect = CGRect(x: width - pillW - 18, y: height - pillH - 18, width: pillW, height: pillH)

        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setFillColor(badgeColor.cgColor)
        ctx.fillPath()

        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: pillRect.minX + padH, y: pillRect.minY + padV + descent)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawCountdownOverlay(
        in ctx: CGContext,
        width: CGFloat,
        height: CGFloat,
        count: Int,
        accent: UIColor
    ) {
        ctx.saveGState()
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.56).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let circleSize = min(width, height) * 0.42
        let circleRect = CGRect(
            x: (width - circleSize) * 0.5,
            y: (height - circleSize) * 0.5,
            width: circleSize,
            height: circleSize
        )
        ctx.setFillColor(accent.withAlphaComponent(0.24).cgColor)
        ctx.fillEllipse(in: circleRect)
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(5)
        ctx.strokeEllipse(in: circleRect)

        let font = UIFont.monospacedDigitSystemFont(ofSize: circleSize * 0.55, weight: .bold)
        let attributed = NSAttributedString(
            string: "\(count)",
            attributes: [
                .font: font,
                .foregroundColor: UIColor.white
            ]
        )
        let line = CTLineCreateWithAttributedString(attributed as CFAttributedString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(
            x: (width - textWidth) * 0.5,
            y: (height - (ascent - descent)) * 0.5
        )
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: - PixelBuffer Pool & SampleBuffer Wrapping

    private func ensurePixelBufferPool(width: Int, height: Int) {
        let targetSize = CGSize(width: width, height: height)
        if poolSize == targetSize, pixelBufferPool != nil {
            return
        }

        pixelBufferPool = nil
        poolSize = targetSize

        let poolAttributes: [CFString: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey: 3
        ]
        let pixelAttributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            // 启用 IOSurface 支持以便 AVSampleBufferDisplayLayer 直接在 GPU 管线显示画中画帧
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]

        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttributes as CFDictionary,
            pixelAttributes as CFDictionary,
            &pool
        )
        if status == kCVReturnSuccess {
            pixelBufferPool = pool
        }
    }

    private func makeSampleBuffer(from pixelBuffer: CVPixelBuffer, presentationTime: CMTime) -> CMSampleBuffer? {
        var formatDesc: CMVideoFormatDescription?
        let descStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        )
        guard descStatus == noErr, let formatDescription = formatDesc else {
            return nil
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )

        var sampleBufferOut: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBufferOut
        )
        guard sampleStatus == noErr, let sampleBuffer = sampleBufferOut else {
            return nil
        }

        // 强制立即显示，避免时间轴缓冲延迟导致画中画卡顿或黑屏
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        return sampleBuffer
    }
}
