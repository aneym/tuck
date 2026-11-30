import AppKit
import CoreGraphics
import Foundation
import OSLog

let commandNotification = Notification.Name("com.aneyman.tuck.command")

struct Config {
    var autoHideSeconds: Double = 10
    var revealOnHover = false
    var startHidden = true
    var rightClickMenu = true
    var rightClickNeedsOption = false
    var hiddenBundleIDs: [String] = []
    var pinnedBundleIDs: [String] = []

    static func load() -> Config {
        var c = Config()
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/tuck/config.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return c }
        if let v = obj["autoHideSeconds"] as? Double { c.autoHideSeconds = v }
        if let v = obj["revealOnHover"] as? Bool { c.revealOnHover = v }
        if let v = obj["startHidden"] as? Bool { c.startHidden = v }
        if let v = obj["rightClickMenu"] as? Bool { c.rightClickMenu = v }
        if let v = obj["rightClickNeedsOption"] as? Bool { c.rightClickNeedsOption = v }
        if let v = obj["hiddenBundleIDs"] as? [String] { c.hiddenBundleIDs = v }
        if let v = obj["pinnedBundleIDs"] as? [String] { c.pinnedBundleIDs = v }
        return c
    }
}

func log(_ s: String) {
    Logger(subsystem: "com.aneyman.tuck.menubar", category: "layout").notice("\(s, privacy: .public)")
    let f = ISO8601DateFormatter()
    print("\(f.string(from: Date())) \(s)")
    fflush(stdout)
}

// MARK: - Menu bar layout (CGWindowList, no permission needed for bounds)

struct BarWindow {
    let owner: String
    let pid: Int
    let frame: CGRect // CG coordinates, origin top-left
}

enum Layout {
    static let ownName = "Tuck"
    static let systemOwners: Set<String> = ["ControlCenter", "Control Center", "SystemUIServer", "Window Server"]

    static func items() -> [BarWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return list.compactMap { w -> BarWindow? in
            guard (w[kCGWindowLayer as String] as? Int) == 25,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let wd = b["Width"], let ht = b["Height"]
            else { return nil }
            let frame = CGRect(x: x, y: y, width: wd, height: ht)
            // Menu bar of the main display only.
            guard frame.minY < 2, frame.height <= 40 else { return nil }
            return BarWindow(owner: w[kCGWindowOwnerName as String] as? String ?? "?",
                             pid: w[kCGWindowOwnerPID as String] as? Int ?? 0,
                             frame: frame)
        }.sorted { $0.frame.minX < $1.frame.minX }
    }

    static func printLayout() {
        for w in items() {
            print(String(format: "%7.1f  %6.1f  %@ (%d)", w.frame.minX, w.frame.width, w.owner, w.pid))
        }
    }
}

// MARK: - Arrange: ⌘-drag every third-party item to the left of the divider

enum Arrange {
    static func run() -> Int32 {
        guard AXIsProcessTrusted() else {
            print("Accessibility is not granted to this process. Grant it (System Settings → Privacy & Security → Accessibility) or ⌘-drag the icons left of the divider by hand.")
            return 2
        }
        CLI.send("show")
        usleep(600_000)
        var moved = 0
        for _ in 0..<40 {
            let items = Layout.items()
            let mine = items.filter { $0.owner == Layout.ownName }
            guard mine.count >= 2 else {
                print("Tuck items not found in the menu bar (found \(mine.count)). Is the app running?")
                return 3
            }
            let divider = mine[0]
            // Anything right of the divider that is neither ours nor a system item.
            guard let target = items.last(where: {
                $0.frame.minX > divider.frame.minX
                    && $0.owner != Layout.ownName
                    && !Layout.systemOwners.contains($0.owner)
            }) else { break }
            let from = CGPoint(x: target.frame.midX, y: target.frame.midY)
            let to = CGPoint(x: divider.frame.minX - 4, y: target.frame.midY)
            print("moving \(target.owner) from x=\(Int(from.x)) to x=\(Int(to.x))")
            commandDrag(from: from, to: to)
            moved += 1
            usleep(500_000)
        }
        print("moved \(moved) item(s)")
        Layout.printLayout()
        return 0
    }

    static func commandDrag(from: CGPoint, to: CGPoint) {
        let src = CGEventSource(stateID: .hidSystemState)
        func mouse(_ type: CGEventType, _ p: CGPoint) {
            guard let e = CGEvent(mouseEventSource: src, mouseType: type,
                                  mouseCursorPosition: p, mouseButton: .left) else { return }
            e.flags = .maskCommand
            e.post(tap: .cghidEventTap)
        }
        if let down = CGEvent(keyboardEventSource: src, virtualKey: 0x37, keyDown: true) {
            down.flags = .maskCommand
            down.post(tap: .cghidEventTap)
        }
        usleep(60_000)
        mouse(.mouseMoved, from)
        usleep(80_000)
        mouse(.leftMouseDown, from)
        usleep(150_000)
        let steps = 16
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y))
            usleep(20_000)
        }
        usleep(120_000)
        mouse(.leftMouseUp, to)
        usleep(60_000)
        if let up = CGEvent(keyboardEventSource: src, virtualKey: 0x37, keyDown: false) {
            up.flags = []
            up.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - CLI

enum CLI {
    static func send(_ cmd: String) {
        DistributedNotificationCenter.default().postNotificationName(
            commandNotification, object: cmd, userInfo: nil, deliverImmediately: true)
    }

    /// Returns an exit code when argv asked for a CLI action; nil means run the app.
    static func handle(_ args: [String]) -> Int32? {
        guard args.count >= 2 else { return nil }
        if #available(macOS 27, *), ["layout", "arrange"].contains(args[1]) {
            print("On macOS 27, choose apps with hiddenBundleIDs in ~/.config/tuck/config.json.")
            return 2
        }
        switch args[1] {
        case "recover":
            if let bundle = Bundle.main.bundleIdentifier,
               NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains(where: {
                   $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
               }) {
                print("Quit Tuck before recovering its menu bar changes.")
                return 2
            }
            do {
                try MenuBarVisibility().restore()
                return 0
            } catch {
                print("Could not restore menu bar apps: \(error.localizedDescription)")
                return 1
            }
        case "show", "hide", "toggle", "quit":
            send(args[1]); return 0
        case "layout":
            Layout.printLayout(); return 0
        case "arrange":
            return Arrange.run()
        case "-h", "--help", "help":
            print("usage: tuck show|hide|toggle|layout|arrange|recover|quit"); return 0
        default:
            print("unknown command: \(args[1])"); return 1
        }
    }
}

// MARK: - App

final class Controller: NSObject {
    static let shownLength: CGFloat = 10
    static let hiddenLength: CGFloat = 10_000

    let config: Config
    let toggle: NSStatusItem
    let divider: NSStatusItem
    private(set) var hidden = false
    private var timer: Timer?
    private var hoverMonitor: Any?

    private let chevronLeft = symbol("chevron.left")
    private let chevronRight = symbol("chevron.right")
    private let line: NSImage = {
        let img = NSImage(size: NSSize(width: 10, height: 16), flipped: false) { rect in
            NSColor.labelColor.withAlphaComponent(0.6).setFill()
            NSRect(x: 4.5, y: 3, width: 1, height: 10).fill()
            return true
        }
        img.isTemplate = true
        return img
    }()

    static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: name)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
    }

    init(config: Config) {
        self.config = config
        let d = UserDefaults.standard
        // First launch: ask AppKit to place us at the right end of the third-party
        // items. Positions are points from the right edge; smaller is further right.
        if d.object(forKey: "NSStatusItem Preferred Position tuck.toggle") == nil {
            d.set(0, forKey: "NSStatusItem Preferred Position tuck.toggle")
            d.set(1, forKey: "NSStatusItem Preferred Position tuck.divider")
        }
        toggle = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        toggle.autosaveName = "tuck.toggle"
        divider = NSStatusBar.system.statusItem(withLength: Controller.shownLength)
        divider.autosaveName = "tuck.divider"
        super.init()

        toggle.button?.target = self
        toggle.button?.action = #selector(toggleClicked)
        toggle.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        toggle.button?.toolTip = "Tuck: click to reveal hidden icons, right-click for menu"
        divider.button?.image = line
        divider.button?.toolTip = "Tuck divider: ⌘-drag icons to the left of this line to hide them"

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(command(_:)), name: commandNotification, object: nil)

        if config.revealOnHover {
            hoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                self?.mouseMoved()
            }
        }
        if config.startHidden { hide() } else { show() }
        if config.rightClickMenu { installRightClickTap() }
    }

    // MARK: right-click on any icon → Tuck / Untuck

    private var tap: CFMachPort?
    private var pendingItem: BarWindow?

    private func installRightClickTap() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(opts) else {
            log("right-click menu off: Accessibility not granted to Tuck.app (prompted); retrying in 30s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.installRightClickTap() }
            return
        }
        let mask = (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.rightMouseUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<Controller>.fromOpaque(refcon).takeUnretainedValue()
            return me.handleTap(type: type, event: event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                                          callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { log("right-click menu off: event tap creation failed"); return }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        log("right-click menu on")
    }

    /// Screen-coordinate x range of one of our own status items (AppKit and CG share x).
    private func xRange(_ item: NSStatusItem) -> ClosedRange<CGFloat>? {
        guard let f = item.button?.window?.frame else { return nil }
        return f.minX...f.maxX
    }

    private func handleTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if config.rightClickNeedsOption && !event.flags.contains(.maskAlternate) { return pass }
        let p = event.location // CG coordinates, origin top-left of the main display
        guard let screen = NSScreen.screens.first, p.y < menuBarHeight(screen) else { return pass }
        if type == .rightMouseUp { return pendingItem == nil ? pass : nil }
        guard let item = Layout.items().first(where: { $0.frame.minX <= p.x && p.x < $0.frame.maxX })
        else { return pass }
        // Our chevron and divider keep their own behaviour; items right of the chevron are
        // macOS-pinned (Control Center, clock) and cannot move.
        if let t = xRange(toggle), t.contains(p.x) || item.frame.minX >= t.upperBound { return pass }
        if !hidden, let d = xRange(divider), d.contains(p.x) { return pass }
        pendingItem = item
        DispatchQueue.main.async { [weak self] in self?.popupItemMenu(at: p, item: item) }
        return nil
    }

    private func popupItemMenu(at p: CGPoint, item: BarWindow) {
        guard let screen = NSScreen.screens.first else { pendingItem = nil; return }
        let dividerMaxX = divider.button?.window?.frame.maxX ?? 0
        let inHiddenZone = item.frame.midX < dividerMaxX
        let menu = NSMenu()
        let move = NSMenuItem(title: inHiddenZone ? "Untuck this icon (keep it visible)" : "Tuck this icon",
                              action: #selector(moveClicked(_:)), keyEquivalent: "")
        move.target = self
        move.representedObject = NSValue(rect: item.frame)
        menu.addItem(move)
        menu.addItem(.separator())
        menu.addItem(withTitle: hidden ? "Show hidden icons" : "Hide icons",
                     action: #selector(menuToggle), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        let where_ = NSPoint(x: p.x, y: screen.frame.maxY - p.y)
        NSApp.activate(ignoringOtherApps: true)
        menu.popUp(positioning: nil, at: where_, in: nil)
        pendingItem = nil
    }

    @objc private func moveClicked(_ sender: NSMenuItem) {
        guard let frame = (sender.representedObject as? NSValue)?.rectValue else { return }
        let wasHidden = hidden
        if wasHidden { show() }
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            if wasHidden { usleep(500_000) }
            var dividerMinX: CGFloat = 0, dividerMaxX: CGFloat = 0, toggleMinX: CGFloat = 0
            DispatchQueue.main.sync {
                dividerMinX = self.divider.button?.window?.frame.minX ?? 0
                dividerMaxX = self.divider.button?.window?.frame.maxX ?? 0
                toggleMinX = self.toggle.button?.window?.frame.minX ?? 0
            }
            let inHiddenZone = frame.midX < dividerMaxX
            let from = CGPoint(x: frame.midX, y: frame.midY)
            let to = CGPoint(x: inHiddenZone ? toggleMinX - 2 : dividerMinX - 4, y: frame.midY)
            log("\(inHiddenZone ? "untuck" : "tuck") icon at x=\(Int(from.x)) → x=\(Int(to.x))")
            Arrange.commandDrag(from: from, to: to)
            DispatchQueue.main.async { self.scheduleAutoHide() }
        }
    }

    // MARK: state

    func show() {
        hidden = false
        divider.length = Controller.shownLength
        divider.button?.image = line
        toggle.button?.image = chevronRight
        scheduleAutoHide()
    }

    func hide() {
        hidden = true
        divider.length = Controller.hiddenLength
        divider.button?.image = nil
        toggle.button?.image = chevronLeft
        timer?.invalidate()
        timer = nil
    }

    private func scheduleAutoHide() {
        timer?.invalidate()
        guard config.autoHideSeconds > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: config.autoHideSeconds, repeats: true) { [weak self] _ in
            guard let self, !self.hidden else { return }
            if self.mouseInMenuBar() { return } // still aiming, wait another round
            self.hide()
        }
    }

    // MARK: mouse

    private func menuBarHeight(_ screen: NSScreen) -> CGFloat {
        max(24, screen.frame.maxY - screen.visibleFrame.maxY)
    }

    private func mouseInMenuBar() -> Bool {
        guard let screen = NSScreen.main else { return false }
        let p = NSEvent.mouseLocation
        return screen.frame.contains(p) && p.y >= screen.frame.maxY - menuBarHeight(screen)
    }

    private func mouseMoved() {
        guard hidden, mouseInMenuBar(), let screen = NSScreen.main else { return }
        let p = NSEvent.mouseLocation
        let zoneStart = (toggle.button?.window?.frame.minX ?? screen.frame.maxX) - 300
        if p.x >= zoneStart { show() }
    }

    // MARK: actions

    @objc private func toggleClicked() {
        if let e = NSApp.currentEvent, e.type == .rightMouseUp || e.modifierFlags.contains(.control) {
            showMenu()
            return
        }
        hidden ? show() : hide()
    }

    @objc private func command(_ note: Notification) {
        switch note.object as? String {
        case "show": show()
        case "hide": hide()
        case "toggle": hidden ? show() : hide()
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: hidden ? "Show hidden icons" : "Hide icons",
                     action: #selector(menuToggle), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let help = NSMenuItem(title: "Setup: ⌘-drag icons to the left of the divider", action: nil, keyEquivalent: "")
        help.isEnabled = false
        menu.addItem(help)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        toggle.menu = menu
        toggle.button?.performClick(nil)
        toggle.menu = nil
    }

    @objc private func menuToggle() { hidden ? show() : hide() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: Controller?
    var nativeController: NativeController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = Config.load()
        log("tuck start autoHide=\(config.autoHideSeconds)s hover=\(config.revealOnHover) startHidden=\(config.startHidden)")
        if #available(macOS 27, *) { nativeController = NativeController(config: config) }
        else { controller = Controller(config: config) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        nativeController?.restore()
    }
}

@main enum Tuck {
    static func main() {
        if let code = CLI.handle(CommandLine.arguments) { exit(code) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
