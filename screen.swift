// CI の枝だけ: 画面の大きさと Dock を変え，ウィザードが画面の使える範囲に入るかを測る
import AppKit
import ApplicationServices
setvbuf(stdout, nil, _IONBF, 0)
let bin = CommandLine.arguments[1]
func sh(_ c: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = ["-c", c]; try? p.run(); p.waitUntilExit() }
func spin(_ s: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }
func attribute(_ e: AXUIElement, _ n: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil }
func text(_ e: AXUIElement, _ n: String) -> String { (attribute(e, n) as? String) ?? "" }
func all(_ e: AXUIElement, _ d: Int = 0) -> [AXUIElement] { d > 40 ? [] : [e] + ((attribute(e, "AXChildren") as? [AXUIElement]) ?? []).flatMap { all($0, d + 1) } }
func frame(_ e: AXUIElement) -> CGRect { var p = CGPoint.zero, z = CGSize.zero
    if let v = attribute(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }; if let v = attribute(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &z) }; return CGRect(origin: p, size: z) }
let display = CGMainDisplayID()
let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? [])
print("使える画面: \(Set(modes.map { "\($0.width)x\($0.height)" }).sorted())")
/// 別のプロセスで読む(NSScreen は起動した時の値を持つため)
func visible() -> String { let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "./visible"); p.standardOutput = o; try? p.run(); p.waitUntilExit(); return String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
func measure(_ name: String, changing: (() -> Void)? = nil) {
    let app = Process(); app.executableURL = URL(fileURLWithPath: bin); app.arguments = ["--open-onboarding"]; app.standardError = FileHandle.nullDevice; app.standardOutput = FileHandle.nullDevice; try? app.run()
    let ax = AXUIElementCreateApplication(app.processIdentifier); var w: AXUIElement?
    for _ in 0..<60 { spin(1); w = ((attribute(ax, "AXWindows") as? [AXUIElement]) ?? []).first { text($0, "AXTitle").contains("初期設定") }; if w != nil { break } }
    spin(2); changing?(); spin(changing == nil ? 0 : 4)
    guard let w else { print("\(name): ウィンドウが出ない"); app.terminate(); return }
    let f = frame(w), next = all(w).first { ["次へ"].contains(text($0, "AXDescription")) || text($0, "AXTitle") == "次へ" }.map(frame) ?? .zero
    let v = visible().split(separator: " ").compactMap { Double($0) } // 画面 幅 高さ，使える範囲 x 上 幅 高さ(左上から)
    let bottom = v[3] + v[5]
    let over = f.maxY - bottom
    print("\(name): 画面 \(Int(v[0]))x\(Int(v[1]))，使える範囲 上 \(Int(v[3])) 高さ \(Int(v[5])) 幅 \(Int(v[4]))，ウィンドウ \(f)，次へ \(next)")
    print("    下にはみ出す \(max(0, over))，「次へ」が使える範囲に\(next.maxY <= bottom && next.maxX <= v[2] + v[4] ? "入る" : "入らない")，画面の外 \(max(0, next.maxY - v[1]))，上に隠れる \(max(0, v[3] - f.minY))")
    let safe = name.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined(); sh("screencapture -x 'ui/\(safe).png'")
    app.terminate(); spin(2)
}
func mode(_ w: Int, _ h: Int) -> Bool { guard let m = modes.first(where: { $0.width == w && $0.height == h }) else { return false }; let ok = CGDisplaySetDisplayMode(display, m, nil) == .success; spin(4); return ok }
func dock(_ size: Int, _ side: String = "bottom", hidden: Bool = false) { sh("defaults write com.apple.dock tilesize -int \(size); defaults write com.apple.dock orientation \(side); defaults write com.apple.dock autohide -bool \(hidden); killall Dock"); spin(5) }
let start = (CGDisplayPixelsWide(display), CGDisplayPixelsHigh(display))
measure("初めの画面 Dock 標準")
for s in [64, 96, 128] { dock(s); measure("初めの画面 Dock \(s)") }
dock(48)
for (w, h) in [(1024, 640), (1024, 665), (1152, 720), (1280, 800), (1280, 720), (1024, 600), (960, 600), (800, 600)] {
    guard mode(w, h) else { print("\(w)x\(h): この機械では選べない"); continue }
    for (n, s, hid) in [("Dock なし", 48, true), ("Dock 48", 48, false), ("Dock 80", 80, false), ("Dock 128", 128, false)] { dock(s, hidden: hid); measure("\(w)x\(h) \(n)") }
    dock(48)
}
_ = mode(start.0, start.1)
if let small = modes.filter({ $0.width >= 900 && $0.height < start.1 }).min(by: { $0.height < $1.height }) {
    measure("開いたまま \(start.0)x\(start.1) から \(small.width)x\(small.height) へ", changing: { _ = mode(small.width, small.height) })
}
