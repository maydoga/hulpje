// Test window: nearly transparent, takes no focus, clicks pass through.
// "server x y" on stdin moves it behind AppKit's back and drops the message about it,
// which is the state Orca is in after a drag to the other display in Mission Control.
import AppKit
@_silgen_name("CGSMainConnectionID") func CID() -> Int32
@_silgen_name("CGSMoveWindow") func CGSMoveWindow(_ c: Int32, _ w: CGWindowID, _ p: UnsafePointer<CGPoint>) -> Int32
setvbuf(stdout, nil, _IONBF, 0)
let app = DoveApp.shared; app.setActivationPolicy(.accessory)
var doof = false
class Doof: NSWindow { override func sendEvent(_ e: NSEvent) {
  if doof, e.type == .appKitDefined, e.subtype == .windowMoved || e.subtype == .screenChanged { return }
  super.sendEvent(e) } }
class DoveApp: NSApplication { override func sendEvent(_ e: NSEvent) {
  if doof, e.type == .appKitDefined, e.subtype == .windowMoved || e.subtype == .screenChanged { return }
  super.sendEvent(e) } }
let w = Doof(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
w.title = "Hulpje proef"; w.alphaValue = 0.03; w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false
w.orderFrontRegardless()
print("klaar")
DispatchQueue.global().async {
  while let l = readLine() { let a = l.split(separator: " ").map(String.init)
    DispatchQueue.main.async {
      if a[0] == "server" { doof = true; DispatchQueue.main.asyncAfter(deadline: .now()+0.2) { doof = false }; var p = CGPoint(x: Double(a[1])!, y: Double(a[2])!); let r = CGSMoveWindow(CID(), CGWindowID(w.windowNumber), &p); print("server", r) }
      if a[0] == "minwidth" { w.minSize = NSSize(width: Double(a[1])!, height: 100); print("min") }
    } }
  exit(0)
}
app.run()
