import SwiftUI

/// 可复用的实时滚动提词画布（用于全屏提词台与内置相机悬浮提词框）
struct PrompterScrollCanvas: View {
    let text: String
    let settings: PrompterSettings
    let progress: Double
    let isCompactOverlay: Bool
    var onManualScrub: (Double) -> Void
    var onTapCanvas: () -> Void

    @State private var measuredTextHeight: CGFloat = 1
    @State private var dragStartProgress: Double? = nil

    private var effectiveFontSize: CGFloat {
        isCompactOverlay ? max(16, CGFloat(settings.fontSize) * 0.72) : CGFloat(settings.fontSize)
    }

    private var effectiveLineSpacing: CGFloat {
        isCompactOverlay ? max(4, CGFloat(settings.lineSpacing) * 0.75) : CGFloat(settings.lineSpacing)
    }

    private var effectivePadding: CGFloat {
        isCompactOverlay ? min(20, CGFloat(settings.horizontalPadding)) : CGFloat(settings.horizontalPadding)
    }

    private var displayContent: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "当前文稿为空，请先在「文稿」页编辑或导入台词。" : text
    }

    var body: some View {
        GeometryReader { geo in
            let viewportHeight = max(1, geo.size.height)
            let guideRatio = isCompactOverlay
                ? min(max(settings.readingGuidePosition, 0.25), 0.5)
                : min(max(settings.readingGuidePosition, 0.18), 0.65)
            let guideY = viewportHeight * guideRatio
            let scrollableDistance = max(1, measuredTextHeight - effectiveFontSize * 0.6)
            let yOffset = guideY - CGFloat(min(max(progress, 0), 1)) * scrollableDistance

            ZStack(alignment: .topLeading) {
                settings.theme.backgroundColor
                    .opacity(isCompactOverlay ? settings.backgroundOpacity : 1.0)

                if settings.showReadingGuide {
                    readingGuideBand(width: geo.size.width, guideY: guideY)
                }

                Text(displayContent)
                    .font(.system(size: effectiveFontSize, weight: .semibold))
                    .lineSpacing(effectiveLineSpacing)
                    .foregroundStyle(settings.theme.textColor)
                    .multilineTextAlignment(.leading)
                    .frame(width: max(60, geo.size.width - effectivePadding * 2), alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { textGeo in
                            Color.clear
                                .onAppear {
                                    measuredTextHeight = max(1, textGeo.size.height)
                                }
                                .onChange(of: textGeo.size.height) { newHeight in
                                    measuredTextHeight = max(1, newHeight)
                                }
                        }
                    )
                    .padding(.horizontal, effectivePadding)
                    .offset(y: yOffset)
                    .scaleEffect(
                        x: settings.isMirroredHorizontally ? -1 : 1,
                        y: settings.isMirroredVertically ? -1 : 1,
                        anchor: .center
                    )

                // 上下边缘柔和渐隐遮罩
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [
                            settings.theme.backgroundColor.opacity(isCompactOverlay ? settings.backgroundOpacity * 0.85 : 0.92),
                            settings.theme.backgroundColor.opacity(0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: min(44, viewportHeight * 0.18))

                    Spacer()

                    LinearGradient(
                        colors: [
                            settings.theme.backgroundColor.opacity(0),
                            settings.theme.backgroundColor.opacity(isCompactOverlay ? settings.backgroundOpacity * 0.85 : 0.92)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: min(44, viewportHeight * 0.18))
                }
                .allowsHitTesting(false)
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture {
                onTapCanvas()
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        if dragStartProgress == nil {
                            dragStartProgress = progress
                        }
                        let base = dragStartProgress ?? progress
                        let deltaFraction = Double(-value.translation.height / scrollableDistance)
                        onManualScrub(min(max(base + deltaFraction, 0), 1))
                    }
                    .onEnded { _ in
                        dragStartProgress = nil
                    }
            )
        }
    }

    private func readingGuideBand(width: CGFloat, guideY: CGFloat) -> some View {
        let bandHeight = effectiveFontSize * 1.48
        return ZStack {
            Rectangle()
                .fill(settings.theme.accentColor.opacity(0.14))
                .frame(width: width, height: bandHeight)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(settings.theme.accentColor.opacity(0.42))
                        .frame(height: 1)
                }
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(settings.theme.accentColor.opacity(0.42))
                        .frame(height: 1)
                }

            HStack {
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: isCompactOverlay ? 9 : 12))
                    .foregroundStyle(settings.theme.accentColor)
                    .padding(.leading, 4)
                Spacer()
                Image(systemName: "arrowtriangle.left.fill")
                    .font(.system(size: isCompactOverlay ? 9 : 12))
                    .foregroundStyle(settings.theme.accentColor)
                    .padding(.trailing, 4)
            }
        }
        .position(x: width * 0.5, y: guideY + effectiveFontSize * 0.45)
        .allowsHitTesting(false)
    }
}
