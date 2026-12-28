import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Types a full text in place of a short one, in every app: ";mail" becomes an address.
@MainActor
final class ReplacementFeature: NSObject, Feature, NSWindowDelegate {
    let name = "Replacements"

    private let engine = ReplacementEngine()
    private let store = ReplacementStore()
    private var watch: Timer?
    private var window: NSWindow?

    var isEnabled: Bool {
        get { isEnabledByDefault }
        set { setEnabled(newValue) }
    }

    func start() {
        guard isEnabled, watch == nil else { return }
        engine.use(store.items)
        store.onChange = { [engine] in engine.use($0) }
        keepListening()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepListening() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    func stop() {
        watch?.invalidate()
        watch = nil
        engine.stop()
    }

    /// Accessibility can be granted or taken away at any moment. Starts as soon as it is
    /// there, and lets go when it is gone: a tap without permission holds up the keyboard.
    private func keepListening() {
        let was = engine.isRunning
        if Accessibility.isTrusted { engine.start() } else { engine.stop() }
        if engine.isRunning != was {
            NSLog("[Hulpje] text replacement %@", engine.isRunning ? "listening" : "stopped, no Accessibility")
        }
    }

    func addMenuItems(to menu: NSMenu) {
        menu.addItem(isEnabled ? "Text Replacement…" : "Text Replacement (off)…", target: self, action: #selector(openWindow))
    }

    // MARK: - Window

    @objc private func openWindow() {
        if window == nil {
            let view = ReplacementsView(
                store: store,
                isOn: { [weak self] in self?.isEnabled ?? false },
                setOn: { [weak self] in self?.isEnabled = $0 },
                problem: { [weak self] in self?.problem }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
                styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Text Replacement"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.moveToActiveSpace]
            window.contentView = NSHostingView(rootView: view)
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { engine.setPaused(true) }
    func windowDidResignKey(_ notification: Notification) { engine.setPaused(false) }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
        store.tidy()
        engine.setPaused(false)
    }

    private var problem: ReplacementProblem? {
        if !Accessibility.isTrusted { return .noAccessibility }
        if IsSecureEventInputEnabled() { return .keyboardLocked(by: Self.keyboardLocker) }
        return nil
    }

    /// The app that holds the keyboard, from the login session's own record.
    private static var keyboardLocker: String? {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              let pid = session["kCGSSessionSecureInputPID"] as? pid_t else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.localizedName
    }
}
