import LinkPresentation
import SwiftUI
import UIKit

/// The system share sheet for `items`, to present from SwiftUI. An image is handed over with
/// its own preview, so the sheet's header shows it instead of a blank file icon. `onComplete`
/// runs once the share is done or given up, when the files are no longer read.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var title = "Tracksip"
    var onComplete: (() -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let shared = items.map { item -> Any in
            guard let image = item as? UIImage else { return item }
            return SharedImage(image: image, title: title)
        }
        let controller = UIActivityViewController(activityItems: shared, applicationActivities: nil)
        if let onComplete {
            controller.completionWithItemsHandler = { _, _, _, _ in onComplete() }
        }
        return controller
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// An image with the preview the share sheet's header draws.
private final class SharedImage: NSObject, UIActivityItemSource {
    let image: UIImage
    let title: String

    init(image: UIImage, title: String) {
        self.image = image
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { image }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { image }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.imageProvider = NSItemProvider(object: image)
        metadata.iconProvider = NSItemProvider(object: image)
        return metadata
    }
}
