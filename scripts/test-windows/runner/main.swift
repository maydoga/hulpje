// Moves a nearly invisible window through every known way the tiling went wrong and
// compares what the window server shows with what it should be. See ../run.sh.
import AppKit
import ApplicationServices
@_silgen_name("_AXUIElementGetWindow") func WID(_ e: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
setvbuf(stdout, nil, _IONBF, 0)
let p = Process(); p.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
let inp = Pipe(), out = Pipe(); p.standardInput = inp; p.standardOutput = out; try! p.run()
func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func zeg(_ s: String) { inp.fileHandleForWriting.write((s+"\n").data(using: .utf8)!); wait(0.25) }
wait(1.0)
var v: CFTypeRef?
AXUIElementCopyAttributeValue(AXUIElementCreateApplication(p.processIdentifier), kAXWindowsAttribute as CFString, &v)
guard let win = (v as? [AXUIElement])?.first else { print("geen venster"); p.terminate(); exit(1) }
var id: CGWindowID = 0; _ = WID(win, &id)
func server() -> CGRect { let i = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as! [[String:Any]])[0]; return CGRect(dictionaryRepresentation: i[kCGWindowBounds as String] as! CFDictionary)! }
func ax() -> CGRect { var a: CFTypeRef?, b: CFTypeRef?; var o = CGPoint.zero, z = CGSize.zero
  AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &a); AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &b)
  AXValueGetValue(a as! AXValue, .cgPoint, &o); AXValueGetValue(b as! AXValue, .cgSize, &z); return CGRect(origin: o, size: z) }
func axPos(_ x: CGFloat, _ y: CGFloat) { var o = CGPoint(x: x, y: y); AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &o)!) }
guard NSScreen.screens.count > 1 else { print("OVERGESLAGEN: deze proef heeft twee schermen nodig"); p.terminate(); exit(2) }
let H = NSScreen.screens[0].frame.height
func vis(_ s: NSScreen) -> CGRect { let f = s.visibleFrame; return CGRect(x: f.minX, y: H - f.maxY, width: f.width, height: f.height) }
_ = NSApplication.shared
var L: CGRect { vis(NSScreen.screens[0]) }
var E: CGRect { vis(NSScreen.screens[1]) }
func links(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: r.minY, width: r.width/2, height: r.height) }
func f(_ r: CGRect) -> String { "(\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)))" }
var fout = 0
func toets(_ naam: String, _ wil: CGRect) { let s = server(), a = ax()
  let ok = abs(s.minX-wil.minX)<=2 && abs(s.minY-wil.minY)<=2 && abs(s.width-wil.width)<=2 && abs(s.height-wil.height)<=2
  if !ok { fout += 1 }
  print(ok ? "GOED " : "FOUT ", naam, "| verwacht", f(wil), "te zien", f(s), "app denkt", f(a)) }
func start(_ s: CGRect) { axPos(s.minX + 50, s.minY + 60); wait(0.1); WindowManager.move(win, to: .maximize); wait(0.5) }
let W: Double = 0.9
let XB = NSScreen.screens[1].frame
func mc() { zeg("server \(XB.minX) \(-L.height)"); print("   nagebootst: te zien", f(server()), "app denkt", f(ax())) }
func rechts(_ r: CGRect) -> CGRect { CGRect(x: r.midX, y: r.minY, width: r.width/2, height: r.height) }
func deel(_ r: CGRect, _ d: Double, rechts: Bool) -> CGRect { let b = floor(r.width * d); return CGRect(x: rechts ? r.maxX - b : r.minX, y: r.minY, width: b, height: r.height) }
func axMaat(_ w: CGFloat, _ h: CGFloat) { var z = CGSize(width: w, height: h); AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &z)!) }
let groep = CommandLine.arguments[2]
wait(0.3)
switch groep {
case "A":
  start(L); toets("1 gewoon, laptop", L)
  start(E); toets("2 gewoon, extern", E)
  start(L); mc(); WindowManager.move(win, to: .maximize); wait(W); toets("3 Mission Control laptop->extern", E)
  WindowManager.move(win, to: .maximize); wait(W); toets("3b nog eens drukken blijft staan", E)
case "B":
  start(E); WindowManager.move(win, to: .leftHalf); wait(0.4); zeg("server 0 120"); print("   nagebootst: te zien", f(server()), "app denkt", f(ax())); WindowManager.move(win, to: .leftHalf); wait(W); toets("4 extern->laptop (17 dec 15:11)", links(L))
  start(L); zeg("server 0 -49"); print("   nagebootst: te zien", f(server()), "app denkt", f(ax())); WindowManager.move(win, to: .maximize); wait(W); toets("5 de 89 punten van 17 dec", L)
  start(L); mc(); WindowManager.move(win, to: .leftHalf); wait(W); toets("6 Mission Control, dan links", links(E))
case "C":
  start(L); WindowManager.move(win, to: .leftHalf); wait(0.08); WindowManager.move(win, to: .maximize); wait(W); toets("7 twee toetsen snel na elkaar", L)
  start(L); mc(); for _ in 0..<4 { WindowManager.move(win, to: .maximize); wait(0.2) }; wait(W); toets("8 na Mission Control vier keer drukken", E)
  start(L); WindowManager.move(win, to: .leftHalf); axPos(300, 200); wait(W); toets("9 zelf wegslepen, Hulpje blijft eraf", CGRect(x: 300, y: 200, width: L.width/2, height: L.height))
case "D":
  start(L); mc(); WindowManager.move(win, to: .leftHalf); wait(0.4); WindowManager.move(win, to: .maximize); wait(W); toets("10 Mission Control, links, dan vol", E)
  start(L); mc(); WindowManager.move(win, to: .rightHalf); wait(W); toets("11 Mission Control, dan rechts", rechts(E))
  axPos(200, 200); wait(0.2); WindowManager.move(win, to: .restore); wait(W); start(L); mc(); let v0 = server(); WindowManager.move(win, to: .maximize); wait(W); WindowManager.move(win, to: .restore); wait(W); print("   restore: was te zien", f(v0), "nu", f(server()))
case "E":
  start(L)
  for (n, d) in [("1/2", 0.5), ("1/3", 1/3), ("2/3", 2/3), ("weer 1/2", 0.5)] { WindowManager.move(win, to: .leftHalf); wait(0.5); toets("12 links, laptop, \(n)", deel(L, d, rechts: false)) }
  WindowManager.move(win, to: .rightHalf); wait(0.5); toets("13 van links naar rechts begint bij 1/2", deel(L, 0.5, rechts: true))
case "F":
  start(E)
  for (n, d) in [("1/2", 0.5), ("1/3", 1/3), ("2/3", 2/3), ("weer 1/2", 0.5)] { WindowManager.move(win, to: .rightHalf); wait(0.5); toets("14 rechts, extern, \(n)", deel(E, d, rechts: true)) }
  start(L); for _ in 0..<3 { WindowManager.move(win, to: .leftHalf); wait(0.1) }; wait(W); toets("15 drie keer snel links", deel(L, 2/3, rechts: false))
case "G":
  start(L); WindowManager.move(win, to: .leftHalf); wait(0.5); mc(); WindowManager.move(win, to: .leftHalf); wait(W); toets("16 links, Mission Control, links begint bij 1/2", deel(E, 0.5, rechts: false))
  WindowManager.move(win, to: .leftHalf); wait(0.5); toets("17 en dan gewoon door naar 1/3", deel(E, 1/3, rechts: false))
  start(L); WindowManager.move(win, to: .leftHalf); wait(0.5); axPos(300, 200); wait(0.3); WindowManager.move(win, to: .leftHalf); wait(0.5); toets("18 zelf weggesleept begint bij 1/2", deel(L, 0.5, rechts: false))
  start(L); axPos(L.minX, L.minY); axMaat(L.width/2, L.height); wait(0.3); WindowManager.move(win, to: .leftHalf); wait(0.5); toets("19 stond al links, gaat naar 1/3", deel(L, 1/3, rechts: false))
case "H":
  // Kan niet smaller dan 1000: 1/2 en 1/3 passen niet, blijft binnen het scherm en loopt door.
  zeg("minwidth 1000"); start(L)
  for (n, b) in [("1/2", 1000.0), ("1/3", 1000.0), ("2/3", 1200.0), ("weer 1/2", 1000.0)] { WindowManager.move(win, to: .rightHalf); wait(0.5); toets("20 minimumbreedte 1000, rechts \(n)", CGRect(x: L.maxX - b, y: L.minY, width: b, height: L.height)) }
case "I":
  for i in 1...2 { start(L); WindowManager.move(win, to: .topHalf); wait(0.5); if i == 2 { WindowManager.move(win, to: .topHalf); wait(0.5) }; toets("21 boven, \(i) keer drukken", CGRect(x: L.minX, y: L.minY, width: L.width, height: floor(L.height/2))) }
  start(L); for _ in 0..<2 { WindowManager.move(win, to: .bottomHalf); wait(0.5) }; toets("22 onder, twee keer drukken", CGRect(x: L.minX, y: L.maxY - floor(L.height/2), width: L.width, height: floor(L.height/2)))
default:
  zeg("minwidth 1100"); start(L); WindowManager.move(win, to: .leftHalf); wait(W); print("   minimumbreedte 1100 op linkerhelft:", f(server()))
  start(L); mc(); wait(0.5); WindowManager.move(win, to: .center); wait(W); print("   midden na Mission Control:", f(server()), "extern", f(E))
}
print("fouten:", fout); p.terminate(); exit(fout == 0 ? 0 : 1)
