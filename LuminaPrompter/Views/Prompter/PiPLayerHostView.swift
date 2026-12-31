import AVFoundation
import SwiftUI
import UIKit

/// 将 AVSampleBufferDisplayLayer 稳定挂载到活跃 UIView 视图树中：
/// iOS 要求画中画源图层必须位于有效视图层级且具备非零尺寸，才能顺利启动悬浮画中画。
struct PiPLayerHostView: UIViewRepresentable {
    @ObservedObject var engine: PiPTeleprompterEngine

    func makeUIView(context: Context) -> PiPLayerContainerUIView {
        let view = PiPLayerContainerUIView(displayLayer: engine.displayLayer)
        view.onAttachedToWindow = { [weak engine] in
            Task { @MainActor in
                engine?.attachToWindowIfNeeded()
            }
        }
        return view
    }

    func updateUIView(_ uiView: PiPLayerContainerUIView, context: Context) {
        uiView.attachDisplayLayerIfNeeded(engine.displayLayer)
    }
}

final class PiPLayerContainerUIView: UIView {
    private weak var hostedLayer: AVSampleBufferDisplayLayer?
    var onAttachedToWindow: (() -> Void)?

    init(displayLayer: AVSampleBufferDisplayLayer) {
        self.hostedLayer = displayLayer
        super.init(frame: .zero)
        backgroundColor = .clear
        clipsToBounds = true
        attachDisplayLayerIfNeeded(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attachDisplayLayerIfNeeded(_ displayLayer: AVSampleBufferDisplayLayer) {
        if displayLayer.superlayer !== layer {
            displayLayer.removeFromSuperlayer()
            layer.addSublayer(displayLayer)
        }
        hostedLayer = displayLayer
        displayLayer.frame = bounds
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hostedLayer?.frame = bounds
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            onAttachedToWindow?()
        }
    }
}
