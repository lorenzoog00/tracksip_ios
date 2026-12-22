import AVFoundation
import SwiftUI
import UIKit

/// Hosts both of the controller's preview layers in one view, so a swap only trades their
/// frames: the big one shrinks into the inset (on top, gaining the white edge) while the
/// inset grows to fill the frame.
/// The front camera, big or small, is mirrored like a mirror; its photo isn't. Placed by
/// `DualCaptureLayout`, like the saved photo, in a frame `size` big.
///
/// `hasFront` and `frontIsMain` are passed as values, not read off `camera`: SwiftUI calls
/// `updateUIView` only when this view's own values change, and the controller is the same
/// object throughout. Read off it, the preview kept the layout of its first frame, made
/// before the front camera was set up: the back camera alone, and a swap that never showed.
struct DualCameraPreview: UIViewRepresentable {
    let camera: DualCameraController
    let size: CGSize
    let hasFront: Bool
    let frontIsMain: Bool
    let animatesSwap: Bool

    func makeUIView(context: Context) -> DualPreviewView {
        let view = DualPreviewView()
        view.backgroundColor = .black
        // Taps go to the SwiftUI button over the inset.
        view.isUserInteractionEnabled = false
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: DualPreviewView, context: Context) {
        let scale = DualCaptureLayout.scale(for: size)
        // The same arrangement as the shot the shutter takes (`CapturePair`).
        let layers = CapturePair.ordered(back: camera.backPreviewLayer,
                                         front: hasFront ? camera.frontPreviewLayer : nil, frontIsMain: frontIsMain)
        view.show(
            main: layers.main,
            inset: layers.inset,
            insetFrame: DualCaptureLayout.insetRect(in: size),
            insetCornerRadius: DualCaptureLayout.cornerRadius * scale,
            insetBorderWidth: DualCaptureLayout.borderWidth * scale,
            animatesSwap: animatesSwap
        )
    }
}

final class DualPreviewView: UIView {
    private var mainLayer: AVCaptureVideoPreviewLayer?
    private var insetLayer: AVCaptureVideoPreviewLayer?
    private var insetFrame = CGRect.zero
    private var insetCornerRadius: CGFloat = 0
    private var insetBorderWidth: CGFloat = 0

    func show(main: AVCaptureVideoPreviewLayer, inset: AVCaptureVideoPreviewLayer?, insetFrame: CGRect,
              insetCornerRadius: CGFloat, insetBorderWidth: CGFloat, animatesSwap: Bool) {
        let swapped = mainLayer != nil && main !== mainLayer
        let shown = [main, inset].compactMap { $0 }
        for old in [mainLayer, insetLayer].compactMap({ $0 }) where !shown.contains(where: { $0 === old }) {
            old.removeFromSuperlayer()
        }
        for previewLayer in shown where previewLayer.superlayer !== layer {
            previewLayer.masksToBounds = true
            previewLayer.cornerCurve = .continuous
            previewLayer.borderColor = UIColor.white.cgColor
            layer.addSublayer(previewLayer)
        }
        mainLayer = main
        insetLayer = inset
        self.insetFrame = insetFrame
        self.insetCornerRadius = insetCornerRadius
        self.insetBorderWidth = insetBorderWidth
        layoutPreviews(animated: swapped && animatesSwap)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutPreviews(animated: false)
    }

    private func layoutPreviews(animated: Bool) {
        // The new inset goes on top at once, so the big one shrinks over the one growing.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mainLayer?.zPosition = 0
        insetLayer?.zPosition = 1
        CATransaction.commit()

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.4)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1))
        } else {
            CATransaction.setDisableActions(true)
        }
        if let mainLayer {
            mainLayer.frame = bounds
            mainLayer.cornerRadius = DSRadius.photo
            mainLayer.borderWidth = 0
        }
        if let insetLayer {
            insetLayer.frame = insetFrame
            insetLayer.cornerRadius = insetCornerRadius
            insetLayer.borderWidth = insetBorderWidth
        }
        CATransaction.commit()
    }
}
