import AppKit
import ServiceManagement

/// The app's menu: playback, channels, settings and links. Right-clicking (or Control-clicking) the menu bar
/// icon shows all of it without opening the popover; the popover's gear shows the same menu minus playback.
/// Both come from `makeMenu`, so they can't drift apart.
@MainActor
final class AppMenu {
    private let player: RadioPlayer
    private let notifier: TrackNotifier
    private var monitor: Any?

    init(player: RadioPlayer, notifier: TrackNotifier) {
        self.player = player
        self.notifier = notifier
    }

    /// "Version 1.3.1", from the bundle.
    static let versionTitle: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return version.map { "Version \($0)" } ?? "Releases"
    }()

    /// SwiftUI's menu bar extra only handles left clicks, so right clicks on its status item are caught here.
    func handleRightClicks() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard let self, let window = event.window, Self.isStatusItem(window),
                  event.type == .rightMouseDown || event.modifierFlags.contains(.control),
                  let view = window.contentView else { return event }
            NSMenu.popUpContextMenu(self.makeMenu(includePlayback: true), with: event, for: view)
            return nil
        }
    }

    /// The gear in the popover.
    func popUpAtMouse() {
        makeMenu(includePlayback: false).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private static func isStatusItem(_ window: NSWindow) -> Bool {
        window.className.contains("StatusBarWindow")
    }

    /// Built fresh each time, so checkmarks and titles show the current state.
    func makeMenu(includePlayback: Bool) -> NSMenu {
        let menu = NSMenu()
        if includePlayback {
            menu.addItem(ActionItem(player.isActive ? "Stop" : "Play \(player.channel.name)") { [player] in player.toggle() })
            menu.addItem(.separator())
            for channel in Channel.allCases {
                let item = ActionItem(channel.name, checked: channel == player.channel) { [player] in player.play(channel) }
                item.image = NSImage(systemSymbolName: channel.symbol, accessibilityDescription: nil)
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        menu.addItem(ActionItem("Launch at login", checked: SMAppService.mainApp.status == .enabled) {
            if SMAppService.mainApp.status == .enabled {
                try? SMAppService.mainApp.unregister()
            } else {
                try? SMAppService.mainApp.register()
            }
        })
        menu.addItem(ActionItem("Notify new tracks", checked: notifier.isEnabled) { [notifier] in
            Task { await notifier.setEnabled(!notifier.isEnabled) }
        })
        let colors = UserDefaults.standard.object(forKey: Channel.colorsKey) as? Bool ?? true
        menu.addItem(ActionItem("Channel colors", checked: colors) {
            UserDefaults.standard.set(!colors, forKey: Channel.colorsKey)
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Send Feedback…") {
            NSWorkspace.shared.open(URL(string: "https://github.com/egno/progradio/issues")!)
        })
        let version = ActionItem(Self.versionTitle) {
            NSWorkspace.shared.open(URL(string: "https://github.com/egno/progradio/releases")!)
        }
        version.toolTip = "See the release notes"
        menu.addItem(version)
        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit Prog Radio Mini", key: "q") { NSApp.terminate(nil) })
        return menu
    }
}

/// A menu item that runs a closure.
private final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, checked: Bool = false, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}
