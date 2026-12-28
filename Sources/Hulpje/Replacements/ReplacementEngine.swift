import AppKit
import Carbon.HIToolbox

/// Sees every key before the app in front does, and types the full text in place of a
/// shortcut. macOS leaves its own text replacement to each app, and many (Electron,
/// terminals, browsers) skip it. This works below the apps, so it works in all of them.
///
/// The text is typed, not pasted, so the clipboard is left alone.
///
/// The tap runs on its own thread: every keystroke on the Mac waits for it, and a busy
/// main thread must never make typing lag. Password fields hide their keys from taps,
/// so nothing typed there ever gets here. Nothing typed is stored or logged.
final class ReplacementEngine {
    /// On the events typed here, so they are never read as input.
    static let marker: Int64 = 0x48554C50 // "HULP"
    /// On the events of scripts/test-replacements. The installed Hulpje leaves those
    /// alone, and the engine in the test looks at nothing else.
    static let testMarker: Int64 = 0x54455354 // "TEST"

    private let lock = NSLock()
    private var matcher = ReplacementMatcher()
    private var paused = false

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    private let isTest: Bool

    init(isTest: Bool = false) { self.isTest = isTest }

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func use(_ replacements: [Replacement]) {
        lock.withLock { matcher = ReplacementMatcher(replacements) }
    }

    /// While Hulpje's own window is in front, or typing ";am" there would expand it.
    func setPaused(_ paused: Bool) {
        lock.withLock {
            self.paused = paused
            matcher.reset()
        }
    }

    // MARK: - Tap

    /// False when macOS refuses, which means Accessibility is missing.
    @discardableResult
    func start() -> Bool {
        if let tap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { proxy, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let engine = Unmanaged<ReplacementEngine>.fromOpaque(info).takeUnretainedValue()
            return engine.handle(proxy, type, event) ? Unmanaged.passUnretained(event) : nil
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        let created = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: callback, userInfo: me)
        guard let created else { return false }

        let source = CFMachPortCreateRunLoopSource(nil, created, 0)
        CFRunLoopAddSource(tapRunLoop(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        self.source = source
        tap = created
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source, let runLoop { CFRunLoopRemoveSource(runLoop, source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        lock.withLock { matcher.reset() }
    }

    private func tapRunLoop() -> CFRunLoop {
        if let runLoop { return runLoop }
        let ready = DispatchSemaphore(value: 0)
        var loop: CFRunLoop!
        let thread = Thread {
            loop = CFRunLoopGetCurrent()
            // An empty run loop returns at once; this port keeps it alive between taps.
            RunLoop.current.add(NSMachPort(), forMode: .common)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Hulpje text replacement"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        runLoop = loop
        return loop
    }

    // MARK: - Keys

    /// False: this key is not passed on.
    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            lock.withLock { matcher.reset() }
            return true
        case .keyDown:
            let origin = event.getIntegerValueField(.eventSourceUserData)
            guard origin != Self.marker, (origin == Self.testMarker) == isTest,
                  let match = lock.withLock({ match(for: event) }) else { return true }
            replace(match, proxy)
            return !match.swallowsKey
        default:
            lock.withLock { matcher.reset() }
            return true
        }
    }

    private func match(for event: CGEvent) -> ReplacementMatcher.Match? {
        guard !paused else { return nil }
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if !event.flags.isDisjoint(with: [.maskCommand, .maskControl]) {
            matcher.reset()
            return nil
        }
        if key == kVK_Delete {
            if event.flags.contains(.maskAlternate) { matcher.reset() } else { matcher.backspace() }
            return nil
        }
        if [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab].contains(key) {
            defer { matcher.reset() }
            return matcher.type("\n")
        }

        var length = 0
        var units = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        let string = String(decoding: units.prefix(length), as: UTF16.self)
        // Arrows and function keys sit in Apple's private range; Escape is a control code.
        guard string.count == 1, let character = string.first, let scalar = string.unicodeScalars.first,
              scalar.value >= 0x20, scalar.value != 0x7F, !(0xF700...0xF8FF).contains(scalar.value) else {
            matcher.reset()
            return nil
        }
        return matcher.type(character)
    }

    /// Posted through the proxy, so it lands before anything typed after the shortcut.
    private func replace(_ match: ReplacementMatcher.Match, _ proxy: CGEventTapProxy) {
        for _ in 0..<match.backspaces {
            post(key: kVK_Delete, text: nil, proxy)
            usleep(1_500)
        }
        // Chromium handles keys and inserted text in separate queues; let the deletes land.
        usleep(8_000)
        // One event carries at most 20 UTF-16 units; never cut a character in half.
        var chunk = ""
        for character in match.text {
            if !chunk.isEmpty, chunk.utf16.count + character.utf16.count > 20 {
                post(key: kVK_Space, text: chunk, proxy)
                usleep(1_500)
                chunk = ""
            }
            chunk.append(character)
        }
        if !chunk.isEmpty { post(key: kVK_Space, text: chunk, proxy) }
    }

    private func post(key: Int, text: String?, _ proxy: CGEventTapProxy) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down) else { continue }
            // Shift may still be held from typing the shortcut.
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            if let text {
                let units = Array(text.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            event.tapPostEvent(proxy)
        }
    }
}
