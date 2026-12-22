import Foundation

/// The demo app's own defaults (it is an app apart from the real one, so nothing here
/// reaches the real app's): "What's new" read and Getting Started done, so nothing for a new
/// account covers the demo, and the ¡Salud! pairs already shown forgotten, so every launch
/// brings tonight's up again.
enum DemoDefaults {
    static func apply() {
        let defaults = UserDefaults.standard
        defaults.set(WhatsNew.id, forKey: WhatsNew.seenKey)
        defaults.set(SetupStep.allCases.reduce(0) { $0 | $1.flag }, forKey: SetupStep.progressKey(userID: DemoCast.me.uid))
        defaults.removeObject(forKey: "social.cheersShown")
    }
}
