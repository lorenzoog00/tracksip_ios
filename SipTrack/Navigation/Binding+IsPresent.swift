import SwiftUI

extension Binding {
    /// True while the optional holds something; set to false, it empties it. Presents a
    /// sheet, a dialog or a pushed screen for as long as its subject is chosen.
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}
