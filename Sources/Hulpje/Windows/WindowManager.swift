import AppKit
import ApplicationServices

/// The window server's id for an Accessibility window. Private, but stable for many
/// macOS releases and used by every window manager; without it there is no exact way
/// to ask where a window is really shown.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Where a window should end up. `restore` puts it back where it was before the
/// first time Hulpje moved it.
enum WindowSlot: String, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf, maximize, center, restore

    /// How much of the screen each next press of the same key takes, back to the start
    /// after the last. Mo's order (21 Dec 2026); Spectacle itself went half, two thirds,
    /// one third.
    var shares: [CGFloat] {
        switch self {
        case .leftHalf, .rightHalf: return [1 / 2, 1 / 3, 2 / 3]
        case .topHalf, .bottomHalf: return [1 / 2]
        case .maximize, .center, .restore: return [1]
        }
    }

    var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .maximize: return "Maximize"
        case .center: return "Center"
        case .restore: return "Restore"
        }
    }
}

/// Moves the focused window of the frontmost app through the Accessibility API.
///
/// Two coordinate systems meet here. Cocoa (`NSScreen`) puts the origin at the
/// bottom-left of the primary display with y growing upwards; the Accessibility API
/// puts it at the top-left with y growing downwards. `flip` converts either way.
enum WindowManager {
    /// Frames captured the first time a window was moved, so `restore` has something
    /// to go back to. Bounded, because windows close and we never hear about it.
    private static var originalFrames: [(element: AXUIElement, frame: CGRect)] = []
    private static let maxRemembered = 24

    /// The last move of a window: what the next press of the same key builds on.
    private struct Move {
        /// Goes up with every move, so a check that is still waiting can tell that a
        /// newer keypress has taken over and leaves the window alone.
        var count: Int
        var slot: WindowSlot
        var step: Int
        /// The screen it was placed on, and the frame the app ended up with.
        var area: CGRect
        var landed: CGRect?
    }
    private static var moves: [CGWindowID: Move] = [:]

    @discardableResult
    static func move(to slot: WindowSlot) -> Bool {
        guard Accessibility.isTrusted else {
            NSLog("[Hulpje] window move aborted, no Accessibility permission")
            return false
        }
        guard let window = focusedWindow() else { return false }
        return move(window, to: slot)
    }

    @discardableResult
    static func move(_ window: AXUIElement, to slot: WindowSlot) -> Bool {
        NSLog("[Hulpje] window %@ for %@", slot.rawValue, appName(of: window))

        if slot == .restore {
            guard let original = rememberedFrame(for: window) else { return false }
            forget(window)
            guard isNativeFullScreen(window) else { return putBack(window, to: original) }
            leaveNativeFullScreen(window)
            afterFullScreenExit(of: window) { putBack(window, to: original) }
            return true
        }

        // A window in native full screen covers the whole display and ignores every
        // position and size we set. Its frame is also worthless as a restore point.
        // So: ask it to leave, wait for the animation, and only then read the frame
        // and place the window.
        if isNativeFullScreen(window) {
            leaveNativeFullScreen(window)
            afterFullScreenExit(of: window) {
                guard let current = shownFrame(of: window) else { return }
                remember(window, frame: current)
                place(window, in: slot, from: current, startOver: true)
            }
            return true
        }

        guard let current = shownFrame(of: window) else {
            NSLog("[Hulpje] window frame unreadable for %@", appName(of: window))
            return false
        }
        remember(window, frame: current)
        return place(window, in: slot, from: current)
    }

    /// `startOver` is for a window that comes out of native full screen: whatever it
    /// looked like before that, this is the first press.
    @discardableResult
    private static func place(
        _ window: AXUIElement,
        in slot: WindowSlot,
        from current: CGRect,
        startOver: Bool = false
    ) -> Bool {
        let area = flip(screen(containing: flip(current)).visibleFrame)
        let step = startOver ? 0 : nextStep(of: window, in: slot, area: area, current: current)
        let target = frame(for: slot, share: slot.shares[step], in: area, current: current)
        return setFrame(target, on: window, slot: slot, step: step, area: area)
    }

    @discardableResult
    private static func putBack(_ window: AXUIElement, to original: CGRect) -> Bool {
        setFrame(original, on: window, slot: .restore, step: 0, area: nil)
    }

    /// Which share of the screen this press asks for. The next one when the window still
    /// stands where the same key left it, the first one in every other case.
    private static func nextStep(of window: AXUIElement, in slot: WindowSlot, area: CGRect, current: CGRect) -> Int {
        let shares = slot.shares
        guard shares.count > 1, let reported = frame(of: window) else { return 0 }

        // Compared with where it landed, not with what was asked: an app with a minimum
        // width never becomes one third, and would otherwise be stuck at that step.
        if let last = moves[windowID(of: window)], last.slot == slot, last.area.isClose(to: area),
           let landed = last.landed, landed.isClose(to: reported) {
            return (last.step + 1) % shares.count
        }

        // Placed there earlier, by hand or before Hulpje restarted. Spectacle looks at the
        // window too. Not when the app is out of date: then it has just been dragged here.
        guard reported.isClose(to: current) else { return 0 }
        let match = shares.firstIndex {
            frame(for: slot, share: $0, in: area, current: current).isClose(to: current)
        }
        return match.map { ($0 + 1) % shares.count } ?? 0
    }

    // MARK: - Geometry

    /// In Accessibility coordinates: y grows downwards, so the top half starts at `minY`.
    private static func frame(for slot: WindowSlot, share: CGFloat, in area: CGRect, current: CGRect) -> CGRect {
        let width = floor(area.width * share)
        let height = floor(area.height * share)
        switch slot {
        case .leftHalf:
            return CGRect(x: area.minX, y: area.minY, width: width, height: area.height)
        case .rightHalf:
            return CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
        case .topHalf:
            return CGRect(x: area.minX, y: area.minY, width: area.width, height: height)
        case .bottomHalf:
            return CGRect(x: area.minX, y: area.maxY - height, width: area.width, height: height)
        case .maximize:
            return area
        case .center:
            let size = CGSize(width: min(current.width, area.width), height: min(current.height, area.height))
            return CGRect(
                x: area.midX - size.width / 2,
                y: area.midY - size.height / 2,
                width: size.width,
                height: size.height
            )
        case .restore:
            return current
        }
    }

    /// Where a window belongs that became `size` instead of the size of `target`. An app
    /// with a minimum width sticks out of the screen on the right; like Spectacle, it is
    /// pushed back until it fits.
    private static func fit(_ target: CGRect, size: CGSize, in area: CGRect?) -> CGRect {
        var rect = CGRect(origin: target.origin, size: size)
        guard let area else { return rect }
        if size.width > target.width { rect.origin.x = max(area.minX, min(rect.minX, area.maxX - size.width)) }
        if size.height > target.height { rect.origin.y = max(area.minY, min(rect.minY, area.maxY - size.height)) }
        return rect
    }

    /// The display the window mostly lives on, by its centre point. Falls back to
    /// the screen with the keyboard focus when the window sits nowhere sensible.
    private static func screen(containing rect: CGRect) -> NSScreen {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        if let hit = NSScreen.screens.first(where: { $0.frame.contains(centre) }) { return hit }
        if let overlapping = NSScreen.screens.max(by: { a, b in
            a.frame.intersection(rect).area < b.frame.intersection(rect).area
        }), overlapping.frame.intersects(rect) {
            return overlapping
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    /// Converts between Cocoa and Accessibility coordinates. The transform is its
    /// own inverse, so one function covers both directions.
    private static func flip(_ rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(
            x: rect.minX,
            y: primaryHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    // MARK: - Accessibility plumbing

    private static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return nil }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)

        // Focused first, then main, then the front-most of all its windows. Finder
        // answers "focused window" with its desktop, one window spanning every
        // display, even while a normal Finder window has the focus. Moving that does
        // nothing, so anything that is not an ordinary window is passed over.
        var candidates: [AXUIElement] = []
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(axApp, attribute as CFString, &value)
            if result == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
                candidates.append(value as! AXUIElement)
            }
        }
        var windows: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windows) == .success,
           let list = windows as? [AXUIElement] {
            candidates.append(contentsOf: list)
        }

        if let window = candidates.first(where: isOrdinaryWindow) { return window }
        NSLog("[Hulpje] no focused window for %@ (%d candidates, none ordinary)",
              app.localizedName ?? "?", candidates.count)
        return nil
    }

    /// A window someone would tile: a standard window, or failing a subrole, one that
    /// fits on a single display. Finder's desktop is neither.
    private static func isOrdinaryWindow(_ window: AXUIElement) -> Bool {
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subrole)
        if (subrole as? String) == (kAXStandardWindowSubrole as String) { return true }

        guard let rect = frame(of: window) else { return false }
        let cocoa = flip(rect)
        let fitsOneScreen = NSScreen.screens.contains { $0.frame.insetBy(dx: -2, dy: -2).contains(cocoa) }
        if !fitsOneScreen || subrole == nil {
            NSLog("[Hulpje] skipped window %@ subrole %@", NSStringFromRect(rect), (subrole as? String) ?? "none")
            return false
        }
        return true
    }

    private static func appName(of window: AXUIElement) -> String {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "pid \(pid)"
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    /// Puts a window at `rect` and makes sure it is really shown there.
    ///
    /// An app can be wrong about where its own window is. Drag Orca (Electron) to the
    /// other display in Mission Control and Orca keeps answering with the old place.
    /// Ask it for that same place and it does nothing, because it thinks it is there
    /// already. So when the app and the window server disagree, the app is first told
    /// where the window stands now; the move after that is a real one.
    ///
    /// Do not correct by adding the difference to the target. That is what Hulpje did
    /// from 17 to 21 Dec 2026, and it threw the window off the screen every time: the
    /// app was out of date, not off by a fixed distance.
    ///
    /// An app with `AXEnhancedUserInterface` switched on (set by assistive tools that
    /// watch other apps) animates every change and drops the ones that arrive while
    /// it is still moving, so it is switched off for the move and restored after.
    @discardableResult
    private static func setFrame(
        _ rect: CGRect,
        on window: AXUIElement,
        slot: WindowSlot,
        step: Int,
        area: CGRect?
    ) -> Bool {
        let before = frame(of: window)
        let shown = serverFrame(of: window)
        let outOfDate = before.flatMap { b in shown.map { !$0.isClose(to: b) } } ?? false

        let result = apply(rect, to: window, in: area, startingFrom: outOfDate ? shown?.origin : nil)
        let landed = frame(of: window)

        NSLog(
            "[Hulpje] window %@ step %d from %@%@ to %@ landed %@ (size %d)",
            appName(of: window),
            step + 1,
            before.map { NSStringFromRect($0) } ?? "?",
            outOfDate ? " but shown \(shown.map { NSStringFromRect($0) } ?? "?")" : "",
            NSStringFromRect(rect),
            landed.map { NSStringFromRect($0) } ?? "?",
            result.rawValue
        )

        let id = windowID(of: window)
        let count = (moves[id]?.count ?? 0) + 1
        moves[id] = Move(count: count, slot: slot, step: step, area: area ?? .null, landed: landed)
        checkShown(window, id: id, target: rect, area: area, move: count)
        return result == .success
    }

    /// Position, then size, then position again: apps that clamp the size while the
    /// window still sits on the old screen end up in the wrong place otherwise. An app
    /// that answers "success" and then ignores the size gets one more try, size first.
    ///
    /// `start` is a place to go to first, for an app that ignores a move to where it
    /// thinks it already is.
    private static func apply(
        _ rect: CGRect,
        to window: AXUIElement,
        in area: CGRect?,
        startingFrom start: CGPoint?
    ) -> AXError {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        let axApp = AXUIElementCreateApplication(pid)
        let enhanced = enhancedUserInterface(of: axApp)
        if enhanced { setEnhancedUserInterface(false, on: axApp) }
        defer { if enhanced { setEnhancedUserInterface(true, on: axApp) } }

        if let start { setPosition(start, of: window) }
        setPosition(rect.origin, of: window)
        let result = setSize(rect.size, of: window)
        setPosition(rect.origin, of: window)

        if let landed = frame(of: window), !landed.isClose(to: rect) {
            setSize(rect.size, of: window)
            setPosition(rect.origin, of: window)
            setSize(rect.size, of: window)
        }
        if let landed = frame(of: window) {
            let fitted = fit(rect, size: landed.size, in: area)
            if !fitted.isClose(to: landed) { setPosition(fitted.origin, of: window) }
        }
        return result
    }

    /// Looks at the window server, which is what Mo sees, until the window stands
    /// where it should. Electron reports a new frame at once and shows it a moment
    /// later, so a difference only counts once the window has stood still for three
    /// reads in a row. Then it gets one more real move, and the outcome lands in the log.
    private static func checkShown(
        _ window: AXUIElement,
        id: CGWindowID,
        target: CGRect,
        area: CGRect?,
        move: Int,
        previous: CGRect? = nil,
        still: Int = 0,
        attempt: Int = 0,
        mayRetry: Bool = true
    ) {
        let interval: TimeInterval = 0.05
        let needStill = 3
        let maxAttempts = 30      // 30 x 0.05s = 1.5s

        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            guard let last = moves[id], last.count == move,
                  let shown = serverFrame(of: window), let reported = frame(of: window)
            else { return }
            if shown.isClose(to: target) {
                moves[id]?.landed = reported
                return
            }

            let stillNow = previous.map { $0.isClose(to: shown, tolerance: 0.5) } == true ? still + 1 : 0
            if stillNow < needStill, attempt < maxAttempts {
                checkShown(window, id: id, target: target, area: area, move: move, previous: shown,
                           still: stillNow, attempt: attempt + 1, mayRetry: mayRetry)
                return
            }

            // Larger than asked and in its place: the app has a minimum size, this is it.
            let wanted = fit(target, size: reported.size, in: area)
            let tooSmall = reported.width < target.width - 2 || reported.height < target.height - 2
            if shown.isClose(to: wanted), !tooSmall {
                moves[id]?.landed = reported
                return
            }

            // Reported somewhere else than where it was left: someone is dragging it, hands off.
            let left = last.landed?.origin ?? target.origin
            let untouched = abs(reported.minX - left.x) <= 2 && abs(reported.minY - left.y) <= 2
            let outOfDate = !shown.isClose(to: reported)
            let misplaced = !reported.isClose(to: wanted)
            let retry = mayRetry && untouched && (outOfDate || tooSmall || misplaced) && stillNow >= needStill
            NSLog("[Hulpje] window %@ shown %@ reported %@ wanted %@, %@",
                  appName(of: window), NSStringFromRect(shown), NSStringFromRect(reported),
                  NSStringFromRect(target), retry ? "once more" : "left alone")
            guard retry else { return }

            // Never the place the app thinks it is at, or it ignores this one too.
            let start = outOfDate ? shown.origin : CGPoint(x: shown.minX, y: shown.minY + 8)
            _ = apply(target, to: window, in: area, startingFrom: start)
            moves[id]?.landed = frame(of: window)
            checkShown(window, id: id, target: target, area: area, move: move, mayRetry: false)
        }
    }

    @discardableResult
    private static func setPosition(_ origin: CGPoint, of window: AXUIElement) -> AXError {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return .failure }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    @discardableResult
    private static func setSize(_ size: CGSize, of window: AXUIElement) -> AXError {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return .failure }
        return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
    }

    private static func windowID(of window: AXUIElement) -> CGWindowID {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(window, &id) == .success ? id : 0
    }

    /// Where Mo sees the window. The app's own answer only when the server has none.
    private static func shownFrame(of window: AXUIElement) -> CGRect? {
        serverFrame(of: window) ?? frame(of: window)
    }

    /// Where the window server shows the window, in the same top-left coordinates as
    /// the Accessibility API. nil when the window has no server id.
    private static func serverFrame(of window: AXUIElement) -> CGRect? {
        let id = windowID(of: window)
        guard id != 0,
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let bounds = info.first?[kCGWindowBounds as String] as? NSDictionary
        else { return nil }
        return CGRect(dictionaryRepresentation: bounds as CFDictionary)
    }

    private static func enhancedUserInterface(of app: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXEnhancedUserInterface" as CFString, &value) == .success
        else { return false }
        return (value as? Bool) == true
    }

    private static func setEnhancedUserInterface(_ on: Bool, on app: AXUIElement) {
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, on ? kCFBooleanTrue : kCFBooleanFalse)
    }

    private static func isNativeFullScreen(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value) == .success
        else { return false }
        return (value as? Bool) == true
    }

    /// A window in native full screen ignores position and size. Ask it to leave
    /// first; apps that do not support the attribute simply refuse.
    private static func leaveNativeFullScreen(_ window: AXUIElement) {
        guard isNativeFullScreen(window) else { return }
        AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse)
    }

    /// Leaving full screen is animated and takes the better part of a second. The
    /// attribute flips immediately, the window keeps moving after, so we poll until
    /// it reports out and then let the animation settle. Bounded: an app that never
    /// leaves gets one last attempt rather than an endless timer.
    private static func afterFullScreenExit(
        of window: AXUIElement,
        attempt: Int = 0,
        then body: @escaping () -> Void
    ) {
        let maxAttempts = 30      // 30 x 0.05s = 1.5s
        let settle: TimeInterval = 0.12

        guard isNativeFullScreen(window), attempt < maxAttempts else {
            DispatchQueue.main.asyncAfter(deadline: .now() + settle) { body() }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            afterFullScreenExit(of: window, attempt: attempt + 1, then: body)
        }
    }

    // MARK: - Restore bookkeeping

    private static func remember(_ window: AXUIElement, frame: CGRect) {
        guard rememberedFrame(for: window) == nil else { return }
        originalFrames.append((window, frame))
        if originalFrames.count > maxRemembered { originalFrames.removeFirst() }
    }

    private static func rememberedFrame(for window: AXUIElement) -> CGRect? {
        originalFrames.first { CFEqual($0.element, window) }?.frame
    }

    private static func forget(_ window: AXUIElement) {
        originalFrames.removeAll { CFEqual($0.element, window) }
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }

    /// Within a couple of points: apps round to their own grid.
    func isClose(to other: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}
