import Foundation

/// The channel the app is playing, shared with the widgets so they fetch nothing while no one listens.
/// The app and the widgets are signed ad hoc, which rules out an App Group; a shared preferences domain,
/// allowed by a sandbox exception in each target's entitlements, carries this one value instead.
enum Listening {
    static let suiteName = "io.github.egno.ProgRadio.shared"
    private static let key = "channel"

    /// Nil while stopped, and while the app isn't running.
    static var channel: Channel? {
        UserDefaults(suiteName: suiteName)?.string(forKey: key).flatMap(Channel.init(rawValue:))
    }

    static func set(_ channel: Channel?) {
        UserDefaults(suiteName: suiteName)?.set(channel?.rawValue, forKey: key)
    }
}
