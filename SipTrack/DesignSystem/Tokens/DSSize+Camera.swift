import CoreGraphics

/// The camera's own sizes. Kept apart from `DSSize.swift` while open pull requests change
/// that file; they can move into it later.
extension DSSize {
    /// The shutter: a white disc in a white ring, as the system camera.
    nonisolated static let shutter: CGFloat = 72
    /// The shutter's ring.
    nonisolated static let shutterRing: CGFloat = 4
}
