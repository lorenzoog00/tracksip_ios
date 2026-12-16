import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// A QR code as an image, drawn on the phone.
nonisolated enum QRCode {
    /// The code for `text`, at least `side` points wide, with hard edges. Each module is a
    /// whole number of points, so nothing in it is blurred. Nil when the text does not fit
    /// in a code.
    static func image(for text: String, side: CGFloat) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage, code.extent.width > 0 else { return nil }
        let scale = max(1, (side / code.extent.width).rounded(.up))
        let scaled = code.samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let drawn = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: drawn)
    }
}
