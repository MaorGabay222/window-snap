// ============================================================
// WindowSnap — native macOS window manager, zero dependencies
//
// fn+ctrl+←        snap left half      (already left?  → move to left monitor)
// fn+ctrl+→        snap right half     (already right? → move to right monitor)
// fn+ctrl+↑        maximize            (already max?   → macOS fullscreen)
// fn+ctrl+↓        exit fullscreen     (not fullscreen? → minimize)
// fn+ctrl+←+↑      top-left corner
// fn+ctrl+←+↓      bottom-left corner
// fn+ctrl+→+↑      top-right corner
// fn+ctrl+→+↓      bottom-right corner
// ============================================================

import Cocoa
import Carbon.HIToolbox

// ── Constants ─────────────────────────────────────────────────────────────────

private let TOLERANCE:        CGFloat = 90
private let FULLSCREEN_DELAY: Double  = 0.70
private let COMBO_WINDOW:     Double  = 0.06
private let WATCHDOG_INTERVAL: Double = 5.0

private let kAXFullScreen = "AXFullScreen" as CFString
private let kAXMinimized  = "AXMinimized"  as CFString

// ── Coordinate conversion ─────────────────────────────────────────────────────

private func mainH() -> CGFloat {
    NSScreen.screens.first { $0.frame.origin == .zero }?.frame.height
        ?? NSScreen.main!.frame.height
}
private func toAX(_ r: CGRect) -> CGRect {
    CGRect(x: r.minX, y: mainH() - r.maxY, width: r.width, height: r.height)
}
private func toAppKit(_ r: CGRect) -> CGRect {
    let h = mainH()
    return CGRect(x: r.minX, y: h - r.minY - r.height, width: r.width, height: r.height)
}

// ── AX helpers ────────────────────────────────────────────────────────────────

private func focusedWindow() -> AXUIElement? {
    guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
    let axApp = AXUIElementCreateApplication(app.processIdentifier)
    var win: AnyObject?
    guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &win) == .success
    else { return nil }
    return (win as! AXUIElement)
}

private func axFrame(of win: AXUIElement) -> CGRect? {
    var posVal: AnyObject?, sizeVal: AnyObject?
    guard AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &posVal) == .success,
          AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeVal) == .success
    else { return nil }
    var pos  = CGPoint.zero
    var size = CGSize.zero
    AXValueGetValue(posVal  as! AXValue, .cgPoint, &pos)
    AXValueGetValue(sizeVal as! AXValue, .cgSize,  &size)
    guard size.width > 0 else { return nil }
    return CGRect(origin: pos, size: size)
}

private func setFrame(_ win: AXUIElement, _ axF: CGRect) {
    var pos  = axF.origin
    var size = axF.size
    if let v = AXValueCreate(.cgPoint, &pos)  { AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, v) }
    if let v = AXValueCreate(.cgSize,  &size) { AXUIElementSetAttributeValue(win, kAXSizeAttribute    as CFString, v) }
    if let v = AXValueCreate(.cgPoint, &pos)  { AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, v) }
}

private func isFullscreen(_ win: AXUIElement) -> Bool {
    var val: AnyObject?
    AXUIElementCopyAttributeValue(win, kAXFullScreen, &val)
    return (val as? Bool) == true
}
private func setFullscreen(_ win: AXUIElement, _ on: Bool) {
    AXUIElementSetAttributeValue(win, kAXFullScreen, on as CFBoolean)
}
private func minimize(_ win: AXUIElement) {
    AXUIElementSetAttributeValue(win, kAXMinimized, true as CFBoolean)
}

// ── Screen helpers ────────────────────────────────────────────────────────────

private extension CGRect { var area: CGFloat { width * height } }

private func screen(for axF: CGRect) -> NSScreen {
    let appKit = toAppKit(axF)
    return NSScreen.screens.max {
        $0.frame.intersection(appKit).area < $1.frame.intersection(appKit).area
    } ?? NSScreen.main!
}
private func screenWest(of s: NSScreen) -> NSScreen? {
    let sorted = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
    guard let i = sorted.firstIndex(of: s), i > 0 else { return nil }
    return sorted[i - 1]
}
private func screenEast(of s: NSScreen) -> NSScreen? {
    let sorted = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
    guard let i = sorted.firstIndex(of: s), i < sorted.count - 1 else { return nil }
    return sorted[i + 1]
}

// ── Snap state ────────────────────────────────────────────────────────────────

private enum SnapState {
    case leftHalf, rightHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case maximized, free
}

private func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < TOLERANCE }

private func currentSnapState(axF: CGRect, sf: CGRect) -> SnapState {
    let f    = toAppKit(axF)
    let hMid = sf.minX + sf.width  * 0.5
    let vMid = sf.minY + sf.height * 0.5

    let atLeft   = near(f.minX,   sf.minX)
    let atRight  = near(f.minX,   hMid)
    let halfW    = near(f.width,  sf.width  * 0.5)
    let halfH    = near(f.height, sf.height * 0.5)
    let fullW    = near(f.width,  sf.width)
    let fullH    = near(f.height, sf.height)
    let atBottom = near(f.minY,   sf.minY)
    let atTop    = near(f.minY,   vMid)

    if atLeft  && atTop    && halfW && halfH { return .topLeft     }
    if atLeft  && atBottom && halfW && halfH { return .bottomLeft  }
    if atRight && atTop    && halfW && halfH { return .topRight    }
    if atRight && atBottom && halfW && halfH { return .bottomRight }
    if atLeft  && halfW && fullH             { return .leftHalf    }
    if atRight && halfW && fullH             { return .rightHalf   }
    if atLeft  && fullW && atBottom && fullH { return .maximized   }
    return .free
}

// ── Snap execution ────────────────────────────────────────────────────────────

private func performSnap(directions: Set<String>) {
    let L = directions.contains("left")
    let R = directions.contains("right")
    let U = directions.contains("up")
    let D = directions.contains("down")

    guard let win = focusedWindow() else { return }

    if L && U { snapCorner("topLeft",     win: win); return }
    if L && D { snapCorner("bottomLeft",  win: win); return }
    if R && U { snapCorner("topRight",    win: win); return }
    if R && D { snapCorner("bottomRight", win: win); return }

    if L { snapSingle("left",  win: win) }
    if R { snapSingle("right", win: win) }
    if U { snapSingle("up",    win: win) }
    if D { snapSingle("down",  win: win) }
}

private func snapCorner(_ corner: String, win: AXUIElement) {
    if isFullscreen(win) {
        setFullscreen(win, false)
        DispatchQueue.main.asyncAfter(deadline: .now() + FULLSCREEN_DELAY) {
            guard let w = focusedWindow() else { return }
            snapCorner(corner, win: w)
        }
        return
    }
    guard let axF = axFrame(of: win) else { return }
    let sf = screen(for: axF).visibleFrame
    let hw = sf.width * 0.5, hh = sf.height * 0.5
    let newFrame: CGRect
    switch corner {
    case "topLeft":     newFrame = CGRect(x: sf.minX,      y: sf.minY + hh, width: hw, height: hh)
    case "bottomLeft":  newFrame = CGRect(x: sf.minX,      y: sf.minY,      width: hw, height: hh)
    case "topRight":    newFrame = CGRect(x: sf.minX + hw, y: sf.minY + hh, width: hw, height: hh)
    case "bottomRight": newFrame = CGRect(x: sf.minX + hw, y: sf.minY,      width: hw, height: hh)
    default: return
    }
    setFrame(win, toAX(newFrame))
}

private func snapSingle(_ direction: String, win: AXUIElement) {
    if direction == "down" {
        if isFullscreen(win) { setFullscreen(win, false) }
        else                 { minimize(win) }
        return
    }

    if isFullscreen(win) {
        setFullscreen(win, false)
        DispatchQueue.main.asyncAfter(deadline: .now() + FULLSCREEN_DELAY) {
            guard let w = focusedWindow() else { return }
            snapSingle(direction, win: w)
        }
        return
    }

    guard let axF = axFrame(of: win) else { return }
    let scr = screen(for: axF)
    let sf  = scr.visibleFrame
    let st  = currentSnapState(axF: axF, sf: sf)

    switch direction {
    case "left":
        let onLeft = st == .leftHalf || st == .topLeft || st == .bottomLeft
        if onLeft, let west = screenWest(of: scr) {
            let wsf = west.visibleFrame
            setFrame(win, toAX(CGRect(x: wsf.minX, y: wsf.minY, width: wsf.width * 0.5, height: wsf.height)))
        } else {
            setFrame(win, toAX(CGRect(x: sf.minX, y: sf.minY, width: sf.width * 0.5, height: sf.height)))
        }
    case "right":
        let onRight = st == .rightHalf || st == .topRight || st == .bottomRight
        if onRight, let east = screenEast(of: scr) {
            let esf = east.visibleFrame
            setFrame(win, toAX(CGRect(x: esf.minX + esf.width * 0.5, y: esf.minY, width: esf.width * 0.5, height: esf.height)))
        } else {
            setFrame(win, toAX(CGRect(x: sf.minX + sf.width * 0.5, y: sf.minY, width: sf.width * 0.5, height: sf.height)))
        }
    case "up":
        if st == .maximized { setFullscreen(win, true) }
        else                { setFrame(win, toAX(sf)) }
    default: break
    }
}

// ── Key tracking ──────────────────────────────────────────────────────────────

private var pressedDirections = Set<String>()
private var pendingSnap: DispatchWorkItem?

private func keyToDirection(_ key: Int) -> String? {
    switch key {
    case kVK_Home:     return "left"
    case kVK_End:      return "right"
    case kVK_PageUp:   return "up"
    case kVK_PageDown: return "down"
    default:           return nil
    }
}

// ── Event tap callback ────────────────────────────────────────────────────────

let tapCallback: CGEventTapCallBack = { _, type, event, _ -> Unmanaged<CGEvent>? in
    let key   = Int(event.getIntegerValueField(.keyboardEventKeycode))
    let flags = event.flags

    guard flags.contains(.maskControl),
          !flags.contains(.maskCommand),
          !flags.contains(.maskAlternate),
          !flags.contains(.maskShift),
          let direction = keyToDirection(key)
    else { return Unmanaged.passUnretained(event) }

    if type == .keyDown {
        DispatchQueue.main.async {
            pressedDirections.insert(direction)
            pendingSnap?.cancel()
            let item = DispatchWorkItem { performSnap(directions: pressedDirections) }
            pendingSnap = item
            DispatchQueue.main.asyncAfter(deadline: .now() + COMBO_WINDOW, execute: item)
        }
        return nil
    }
    if type == .keyUp {
        DispatchQueue.main.async { pressedDirections.remove(direction) }
        return nil
    }
    return Unmanaged.passUnretained(event)
}

// ── App delegate ──────────────────────────────────────────────────────────────

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var eventTap:   CFMachPort!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // no Dock icon
        setupMenuBar()

        guard createEventTap() else {
            showAccessibilityError()
            return
        }
        startWatchdog()
    }

    // ── Menu bar ──────────────────────────────────────────────────────────────

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let btn = statusItem.button {
            btn.image = NSImage(systemSymbolName: "rectangle.split.2x1",
                                accessibilityDescription: "WindowSnap")
            btn.image?.isTemplate = true   // adapts to dark/light menu bar
        }

        let menu = NSMenu()

        let header = NSMenuItem(title: "WindowSnap  —  Active", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let shortcuts: [(String, String)] = [
            ("fn+ctrl+←",      "Left half  /  prev monitor"),
            ("fn+ctrl+→",      "Right half  /  next monitor"),
            ("fn+ctrl+↑",      "Maximize  /  fullscreen"),
            ("fn+ctrl+↓",      "Exit fullscreen  /  minimize"),
            ("fn+ctrl+← + ↑",  "Top-left corner"),
            ("fn+ctrl+← + ↓",  "Bottom-left corner"),
            ("fn+ctrl+→ + ↑",  "Top-right corner"),
            ("fn+ctrl+→ + ↓",  "Bottom-right corner"),
        ]

        for (key, desc) in shortcuts {
            let item = NSMenuItem(title: "  \(key)    \(desc)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit WindowSnap",
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))
        statusItem.menu = menu
    }

    // ── Event tap setup ───────────────────────────────────────────────────────

    @discardableResult
    private func createEventTap() -> Bool {
        let mask = CGEventMask(
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)
        )
        guard let tap = CGEvent.tapCreate(
            tap:              .cgSessionEventTap,
            place:            .headInsertEventTap,
            options:          .defaultTap,
            eventsOfInterest: mask,
            callback:         tapCallback,
            userInfo:         nil
        ) else { return false }

        eventTap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    // ── Watchdog: re-enable tap if system disables it ─────────────────────────

    private func startWatchdog() {
        Timer.scheduledTimer(withTimeInterval: WATCHDOG_INTERVAL, repeats: true) { [weak self] _ in
            guard let tap = self?.eventTap else { return }
            if !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        }
    }

    // ── Accessibility error ────────────────────────────────────────────────────

    private func showAccessibilityError() {
        let alert = NSAlert()
        alert.alertStyle       = .warning
        alert.messageText      = "WindowSnap needs Accessibility permission"
        alert.informativeText  = "System Settings → Privacy & Security → Accessibility → click (+) → add window-snap"
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Quit")

        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
            )
        }
        NSApp.terminate(nil)
    }
}

// ── Entry point ───────────────────────────────────────────────────────────────

let app      = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
