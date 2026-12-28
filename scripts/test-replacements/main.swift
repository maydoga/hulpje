import AppKit
import SwiftUI

// Sends marked key events through the engine's real, session-wide event tap. A second tap
// at the very end catches everything marked and hands it to a text view of this process.
// So nothing reaches the app in front, and what the user types meanwhile passes untouched.
// With a path as argument it only writes pictures of the window there.

setvbuf(stdout, nil, _IONBF, 0)
DispatchQueue.global().asyncAfter(deadline: .now() + 30) { print("FOUT  de proef hangt, gestopt na 30 seconden"); exit(1) }
var failures = 0
func check(_ name: String, _ got: String, _ want: String) {
    if got == want { print("GOED  \(name)") } else { failures += 1; print("FOUT  \(name): \(got.debugDescription), verwacht \(want.debugDescription)") }
}

let long = "Een lange tekst met é, 👩‍👩‍👧 en € erin, ruim langer dan de twintig tekens van één event."
let items = [
    Replacement(trigger: ";am", text: "someone@example.com"), Replacement(trigger: ";a", text: "kort"),
    Replacement(trigger: ";cp", text: "commit push deploy"), Replacement(trigger: "mvg", text: "Met vriendelijke groet"),
    Replacement(trigger: ";lang", text: long), Replacement(trigger: ";leeg", text: ""),
]

// What the matcher makes of a string, without events. "<" is backspace, "|" a click.
func simulate(_ keys: String) -> String {
    var matcher = ReplacementMatcher(items), out = ""
    for key in keys {
        if key == "<" { matcher.backspace(); out = String(out.dropLast()); continue }
        if key == "|" { matcher.reset(); continue }
        let match = matcher.type(key)
        if let match { out = String(out.dropLast(match.backspaces)) + match.text }
        if match?.swallowsKey != true { out.append(key) }
    }
    return out
}
check("direct bij de laatste letter", simulate("mail ;am"), "mail someone@example.com")
check("ook vast aan een woord", simulate("x;cp"), "xcommit push deploy")
check("twee achter elkaar", simulate(";cp;am"), "commit push deploysomeone@example.com")
check("typefout hersteld", simulate(";ax<m"), "someone@example.com")
check("begin van een langere wacht op spatie", simulate(";a "), "kort ")
check("letters alleen als heel woord", simulate("mvg, amvg mvgx "), "Met vriendelijke groet, amvg mvgx ")
check("ook bij Return", simulate("mvg\n"), "Met vriendelijke groet\n")
check("klik ertussen: niets", simulate(";a|m"), ";am")
check("zonder tekst: niets", simulate(";leeg "), ";leeg ")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

MainActor.assumeIsolated {
    // The store: import, saving, delete and undo, in a settings file of its own.
    let suite = "hulpje.test.\(getpid())"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.set([["on": 1, "replace": ";z", "with": "zet"], ["on": 1, "replace": ";b", "with": "bee"],
                  ["on": 0, "replace": ";uit", "with": "uit"]], forKey: "NSUserDictionaryReplacementItems")
    @MainActor func list(_ s: ReplacementStore) -> String { s.items.map(\.trigger).joined(separator: " ") }
    let store = ReplacementStore(defaults: defaults)
    check("overgenomen uit macOS", list(store), ";b ;z")
    store.remove(store.items[0].id)
    check("verwijderd en bewaard", list(ReplacementStore(defaults: defaults)), ";z")
    store.undoRemove()
    check("teruggezet en bewaard", list(ReplacementStore(defaults: defaults)), ";b ;z")
    _ = store.add()
    store.items[2].trigger = ";b"; store.items[2].text = "dubbel"
    check("dubbele wordt gemeld", "\(store.isDuplicate(store.items[0])) \(store.isDuplicate(store.items[2]))", "false true")

    if CommandLine.arguments.count > 1 {
        let dir = CommandLine.arguments[1]
        @MainActor func picture(_ file: String, _ rows: [(String, String)], dark: Bool, on: Bool = true,
                     problem: ReplacementProblem? = nil, removeFirst: Bool = false) {
            store.items = rows.map { Replacement(trigger: $0.0, text: $0.1) }
            if removeFirst { store.remove(store.items[0].id) }
            let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 560, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = NSHostingView(rootView: ReplacementsView(store: store, isOn: { on }, setOn: { _ in }, problem: { problem }))
            window.orderBack(nil)
            RunLoop.main.run(until: Date() + 0.8)
            let view = window.contentView!.superview!
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(file).png"))
            window.orderOut(nil)
        }
        let rows = [(";am", "someone@example.com"), (";ar", "register@example.com"), (";btw", "NL000000000B00"),
                    (";ck", "club kennismaking"), (";cp", "commit push deploy"), (";maf", "me@example.com"),
                    (";po", "podcast opname"), (";pv", "podcast voorbespreking"), (";wf", "Waiting for")]
        picture("licht", rows, dark: false)
        picture("donker", rows, dark: true)
        picture("fout", rows + [(";am", "nog een"), ("", "")], dark: true, problem: .noAccessibility)
        picture("slot", rows, dark: false, problem: .keyboardLocked(by: "1Password"))
        picture("verwijderd", rows, dark: true, removeFirst: true)
        picture("uit", rows, dark: true, on: false)
        picture("leeg", [], dark: true)
        defaults.removePersistentDomain(forName: suite)
        exit(0)
    }
    defaults.removePersistentDomain(forName: suite)
}

// The real thing: key events in, through the tap, into a text view.
let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
let text = NSTextView(frame: window.contentView!.bounds)
// Its correction bubble waits for a click that never comes.
text.isAutomaticSpellingCorrectionEnabled = false
text.isAutomaticTextReplacementEnabled = false
text.isAutomaticTextCompletionEnabled = false
text.isContinuousSpellCheckingEnabled = false
text.isAutomaticQuoteSubstitutionEnabled = false
window.contentView!.addSubview(text)
window.makeFirstResponder(text)
window.orderBack(nil)

let tapQueue = NSLock()
var caught: [CGEvent] = []
let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
var reviveCatcher: () -> Void = {}
let catcher = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
    // macOS switches a slow tap off. Without this one the test would type into the app in front.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { reviveCatcher() }
    let origin = event.getIntegerValueField(.eventSourceUserData)
    guard origin == ReplacementEngine.marker || origin == ReplacementEngine.testMarker else { return Unmanaged.passUnretained(event) }
    if type == .keyDown, let copy = event.copy() { tapQueue.withLock { caught.append(copy) } }
    return nil
}, userInfo: nil)
guard let catcher else { print("OVERGESLAGEN  echte toetsen: deze terminal heeft geen Toegankelijkheid"); exit(failures == 0 ? 2 : 1) }
reviveCatcher = { CGEvent.tapEnable(tap: catcher, enable: true) }
let catcherThread = Thread {
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, catcher, 0), .commonModes)
    CGEvent.tapEnable(tap: catcher, enable: true)
    CFRunLoopRun()
}
catcherThread.qualityOfService = .userInteractive
catcherThread.start()
usleep(200_000)

func send(_ code: CGKeyCode, _ string: String?) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: ReplacementEngine.testMarker)
        if let string {
            let units = Array(string.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        event.post(tap: .cgSessionEventTap)
    }
}

/// F20 does nothing anywhere. Only when the catcher gets it is it safe to send letters.
func isSafe() -> Bool {
    for _ in 0..<10 {
        tapQueue.withLock { caught.removeAll() }
        send(90, nil)
        for _ in 0..<20 {
            usleep(10_000)
            if tapQueue.withLock({ !caught.isEmpty }) { return true }
        }
    }
    return false
}
guard isSafe() else { print("OVERGESLAGEN  echte toetsen: de vanger krijgt ze niet (wachtwoordveld open?)"); exit(failures == 0 ? 2 : 1) }

let engine = ReplacementEngine(isTest: true)
engine.use(items)
check("luistert", "\(engine.start())", "true")

// Never a real Return: if one slipped through it would send whatever stands in front.
func press(_ keys: String) {
    guard isSafe() else { print("FOUT  gestopt: de vanger krijgt de toetsen niet meer"); exit(1) }
    tapQueue.withLock { caught.removeAll() }
    for key in keys {
        guard CGEvent.tapIsEnabled(tap: catcher) else { print("FOUT  gestopt: macOS zette de vanger uit"); exit(1) }
        send(0, String(key))
    }
}
var pausedNow = false
func typed(_ keys: String) -> String {
    text.string = ""
    engine.setPaused(pausedNow) // Also forgets the previous sentence, as a click would.
    press(keys)
    usleep(500_000)
    for event in tapQueue.withLock({ caught }) {
        // A text view in the background ignores the delete key, so that one is done by hand.
        if event.getIntegerValueField(.keyboardEventKeycode) == 51 { text.deleteBackward(nil) }
        else { NSEvent(cgEvent: event).map(text.keyDown) }
    }
    return text.string
}

check("toetsen: gewone tekst blijft", typed("hallo daar"), "hallo daar")
check("toetsen: afkorting, en meteen doortypen", typed("naar ;am graag"), "naar someone@example.com graag")
check("toetsen: wachtende met spatie", typed(";a en door"), "kort en door")
check("toetsen: heel woord met komma", typed("mvg, Mo"), "Met vriendelijke groet, Mo")
check("toetsen: lang, met emoji", typed(";lang!"), long + "!")
pausedNow = true
check("toetsen: gepauzeerd", typed(";am"), ";am")
pausedNow = false
engine.stop()
check("toetsen: uit", typed(";am"), ";am")
engine.start()
check("toetsen: weer aan", typed(";am"), "someone@example.com")
exit(failures == 0 ? 0 : 1)
