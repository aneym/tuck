import AppKit
import Foundation

struct MenuBarPreferences {
    enum Failure: LocalizedError {
        case unreadable
        case defaultsFailed

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Cannot read the macOS Menu Bar application list. Check Tuck’s Full Disk Access in System Settings."
            case .defaultsFailed: return "Cannot update the macOS Menu Bar application list."
            }
        }
    }

    private static let key = "trackedApplications"
    private var domain: [String: Any]
    private var rows: [Any]

    init(data: Data) throws {
        guard let domain = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let list = domain[Self.key] as? Data,
              let rows = try PropertyListSerialization.propertyList(from: list, format: nil) as? [Any],
              rows.count.isMultiple(of: 2) else { throw Failure.unreadable }
        self.domain = domain
        self.rows = rows
    }

    mutating func setAllowed(_ allowed: Bool, for targets: Set<String>) throws -> Set<String> {
        var changed: Set<String> = []
        for index in stride(from: 0, to: rows.count, by: 2) {
            guard let key = rows[index] as? [String: Any],
                  let bundle = (key["bundle"] as? [String: Any])?["_0"] as? String,
                  targets.contains(bundle) else { continue }
            guard var value = rows[index + 1] as? [String: Any],
                  let wasAllowed = value["isAllowed"] as? Bool else { throw Failure.unreadable }
            if wasAllowed != allowed {
                value["isAllowed"] = allowed
                rows[index + 1] = value
                changed.insert(bundle)
            }
        }
        return changed
    }

    func encoded() throws -> Data {
        var updatedDomain = domain
        updatedDomain[Self.key] = try PropertyListSerialization.data(fromPropertyList: rows, format: .binary, options: 0)
        return try PropertyListSerialization.data(fromPropertyList: updatedDomain, format: .binary, options: 0)
    }
}

struct MenuBarVisibility {
    private let domain = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter").path
    private let journal = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/state/tuck/hidden-bundles.json")

    func hide(_ targets: Set<String>) throws -> Set<String> {
        guard !targets.isEmpty else { return [] }
        var preferences = try read()
        let changed = try preferences.setAllowed(false, for: targets)
        guard !changed.isEmpty else { return [] }
        let update = try preferences.encoded()
        try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(changed.sorted()).write(to: journal, options: .atomic)
        try write(update)
        return changed
    }

    func restore() throws {
        guard FileManager.default.fileExists(atPath: journal.path) else { return }
        let targets = Set(try JSONDecoder().decode([String].self, from: Data(contentsOf: journal)))
        if !targets.isEmpty {
            var preferences = try read()
            if try !preferences.setAllowed(true, for: targets).isEmpty {
                try write(preferences.encoded())
            }
        }
        try FileManager.default.removeItem(at: journal)
    }

    private func read() throws -> MenuBarPreferences {
        try MenuBarPreferences(data: defaults(["export", domain, "-"]))
    }

    private func write(_ data: Data) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tuck-\(UUID().uuidString).plist")
        try data.write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try defaults(["import", domain, file.path])
    }

    private func defaults(_ arguments: [String]) throws -> Data {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw MenuBarPreferences.Failure.defaultsFailed }
        return data
    }
}

final class NativeController: NSObject {
    private let config: Config
    private let visibility = MenuBarVisibility()
    private let toggle = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let showIcon = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Show hidden icons")
    private let hideIcon = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Hide icons")
    private var hidden = false
    private var timer: Timer?
    private var hoverMonitor: Any?
    private var hoverWasInside = false
    private var visibilityError: String?

    init(config: Config) {
        self.config = config
        super.init()
        toggle.autosaveName = "tuck.toggle"
        toggle.button?.target = self
        toggle.button?.action = #selector(clicked)
        toggle.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(command(_:)), name: commandNotification, object: nil)
        if config.revealOnHover {
            hoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                self?.hoverChanged()
            }
        }
        refreshButton()
        if config.startHidden { hide() } else { restore() }
    }

    deinit {
        if let hoverMonitor { NSEvent.removeMonitor(hoverMonitor) }
    }

    @discardableResult
    func restore() -> Bool {
        timer?.invalidate()
        timer = nil
        do {
            try visibility.restore()
            hidden = false
            visibilityError = nil
            refreshButton()
            return true
        } catch {
            report(error, operation: "restore")
            return false
        }
    }

    private func hide() {
        guard !hidden, restore() else { return }
        let ownBundle = Bundle.main.bundleIdentifier ?? "com.aneyman.tuck.menubar"
        let pinned = Set(config.pinnedBundleIDs).union([ownBundle, "com.apple.controlcenter", "com.apple.MenuBarAgent"])
        let targets = Set(config.hiddenBundleIDs).subtracting(pinned)
        do {
            let changed = try visibility.hide(targets)
            hidden = !changed.isEmpty
            refreshButton()
            log("Tucked \(changed.count) menu bar apps")
        } catch {
            restore()
            report(error, operation: "tuck")
        }
    }

    private func report(_ error: Error, operation: String) {
        visibilityError = error.localizedDescription
        refreshButton()
        log("Could not \(operation) menu bar apps: \(error.localizedDescription)")
    }

    private func show() {
        guard hidden, restore(), config.autoHideSeconds > 0 else { return }
        scheduleHide(after: config.autoHideSeconds)
    }

    private func scheduleHide(after seconds: TimeInterval) {
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.pointerScreen() != nil { self.scheduleHide(after: 1) }
            else { self.hide() }
        }
    }

    private func pointerScreen() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { screen in
            screen.frame.contains(point) && point.y >= screen.frame.maxY - max(24, NSStatusBar.system.thickness)
        }
    }

    private func hoverChanged() {
        let inside = pointerScreen().map { NSEvent.mouseLocation.x >= $0.frame.maxX - 360 } ?? false
        let entered = inside && !hoverWasInside
        hoverWasInside = inside
        if entered { show() }
    }

    private func refreshButton() {
        toggle.button?.image = hidden ? showIcon : hideIcon
        toggle.button?.toolTip = visibilityError ?? (hidden ? "Show hidden icons" : "Hide icons")
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            if let visibilityError {
                menu.addItem(withTitle: visibilityError, action: nil, keyEquivalent: "")
                menu.addItem(.separator())
            }
            menu.addItem(withTitle: hidden ? "Show hidden icons" : "Hide icons",
                         action: #selector(flip), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            toggle.menu = menu
            toggle.button?.performClick(nil)
            toggle.menu = nil
        } else {
            flip()
        }
    }

    @objc private func flip() { hidden ? show() : hide() }

    @objc private func command(_ note: Notification) {
        switch note.object as? String {
        case "show": show()
        case "hide": hide()
        case "toggle": flip()
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }
}
