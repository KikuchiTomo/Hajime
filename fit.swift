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
func post(_ code: CGKeyCode, _ flags: CGEventFlags = [], _ pid: pid_t) { for d in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: d)!; e.flags = flags; e.postToPid(pid) }; spin(0.4) }
func click(_ r: CGRect) { for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGPoint(x: r.midX, y: r.midY), mouseButton: .left)?.post(tap: .cghidEventTap); spin(0.05) }; spin(0.9) }
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; print("\(ok ? "合" : "否") \(what)") }
final class Run {
    let p = Process(); let ax: AXUIElement; var pid: pid_t { p.processIdentifier }
    init() { p.executableURL = URL(fileURLWithPath: bin); p.arguments = ["--open-onboarding"]; p.standardError = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; try? p.run(); ax = AXUIElementCreateApplication(p.processIdentifier)
        for _ in 0..<60 { spin(1); if window != nil { break } }; spin(2) }
    var window: AXUIElement? { ((attribute(ax, "AXWindows") as? [AXUIElement]) ?? []).first { text($0, "AXTitle").contains("初期設定") } }
    var frameNow: CGRect { window.map(frame) ?? .zero }
    var scale: CGFloat { frameNow.width / 900 }
    func parts() -> [(String, AXUIElement)] { guard let w = window else { return [] }
        return all(w).compactMap { e in let r = text(e, "AXRole"); guard ["AXButton", "AXStaticText", "AXHeading", "AXSlider", "AXCheckBox", "AXSwitch", "AXPopUpButton"].contains(r) else { return nil }
            let n = text(e, "AXDescription") + text(e, "AXTitle") + (r == "AXStaticText" ? text(e, "AXValue") : ""); return n.isEmpty || e == w ? nil : (r + " " + n, e) } }
    func find(_ n: String) -> CGRect? { parts().first { $0.0.hasPrefix("AXButton " + n) }.map { frame($0.1) } }
    var title: String { parts().first { $0.0.hasPrefix("AXHeading") }?.0 ?? "(なし)" }
    /// ウィンドウの左上から，縮める前の大きさに直した位置
    func layout() -> [String: CGRect] { let f = frameNow, s = scale; var o: [String: CGRect] = [:]
        for (n, e) in parts() { let r = frame(e); o[n] = CGRect(x: (r.minX - f.minX) / s, y: (r.minY - f.minY) / s, width: r.width / s, height: r.height / s) }; return o }
    func go(_ page: Int) { NSRunningApplication(processIdentifier: pid)?.activate(); spin(0.3)
        for _ in 0..<80 where !title.contains("Hajime IME の初期設定") { post(33, .maskCommand, pid) }; for _ in 1..<page { post(30, .maskCommand, pid) }; spin(1) }
    func tabs() -> [String] { (0..<14).map { _ in post(48, [], pid); return attribute(ax, "AXFocusedUIElement").map { text($0 as! AXUIElement, "AXDescription") } ?? "" } }
    func inside(_ name: String) { let v = visible().split(separator: " ").compactMap { Double($0) }, f = frameNow
        let ok = f.minX >= v[2] - 0.5 && f.maxX <= v[2] + v[4] + 0.5 && f.minY >= v[3] - 0.5 && f.maxY <= v[3] + v[5] + 0.5
        check(ok, "\(name): 使える範囲 \(v)，ウィンドウ \(f)，割合 \(scale)")
        let safe = name.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined(); sh("screencapture -x 'ui/\(safe).png'") }
    func stop() { p.terminate(); spin(2) }
}
func mode(_ w: Int, _ h: Int) -> Bool { guard let m = modes.first(where: { $0.width == w && $0.height == h }) else { return false }; let ok = CGDisplaySetDisplayMode(display, m, nil) == .success; spin(4); return ok }
func dock(_ size: Int, _ side: String = "bottom", hidden: Bool = false) { sh("defaults write com.apple.dock tilesize -int \(size); defaults write com.apple.dock orientation \(side); defaults write com.apple.dock autohide -bool \(hidden); killall Dock"); spin(5) }
let start = (CGDisplayPixelsWide(display), CGDisplayPixelsHigh(display))
let pages = [1, 4, 5, 7, 8]
let r = Run(); r.inside("入る画面"); check(r.scale == 1, "入る画面では縮めない")
var base: [Int: [String: CGRect]] = [:], order: [Int: [String]] = [:]
for p in pages { r.go(p); base[p] = r.layout(); order[p] = r.tabs(); print("  もとの Tab \(p): \(order[p]!)") }
func compare(_ name: String) {
    for p in pages { r.go(p); let now = r.layout(); var worst: CGFloat = 0, what = ""
        for (n, a) in base[p]! where !(p == 7 && n.contains("通知")) { guard let b = now[n] else { check(false, "\(name) \(p) ページ目: \(n) が無い"); continue }
            let d = max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.width - b.width), abs(a.height - b.height)); if d > worst { worst = d; what = n } }
        check(worst <= 2.5, "\(name) \(p) ページ目: 部品 \(now.count) 個，縮める前の位置との差の最大 \(worst) \(what)")
        let t = r.tabs(); check(Set(t) == Set(order[p]!) && Set(t).count > 2, "\(name) \(p) ページ目: Tab で移る先が同じ \(t)") }
}
func mouse(_ name: String) {
    r.go(1); let t1 = r.title; if let b = r.find("次へ") { click(b) }; let t2 = r.title; check(t1 != t2 && t2.contains("切り替え"), "\(name): 「次へ」の読み上げの枠の真ん中を押すと進む(\(t2))")
    if let b = r.find("戻る") { click(b) }; check(r.title == t1, "\(name): 「戻る」を押すと戻る(\(r.title))")
    r.go(7); if let e = r.parts().first(where: { $0.0.hasPrefix("AXCheckBox") || $0.0.hasPrefix("AXSwitch") || $0.0 == "AXButton 更新を自動で確認" }) {
        func v() -> String { (attribute(e.1, "AXValue") as? NSNumber)?.stringValue ?? "?" }; let a = v(); click(frame(e.1)); let b = v(); check(a != b, "\(name): スイッチを押すと切り替わる(\(a) → \(b))"); click(frame(e.1)) } else { check(false, "\(name): スイッチが見つからない") }
    r.go(4); if let e = r.parts().first(where: { $0.0.hasPrefix("AXSlider") }) { func v() -> String { (attribute(e.1, "AXValue") as? NSNumber)?.stringValue ?? "?" }
        for (at, wanted) in [(0.15, 0.3), (0.8, 1.2), (0.5, 0.8), (0.15, 0.3), (0.8, 1.2)] { let f = frame(e.1); click(CGRect(x: f.minX + f.width * at, y: f.midY, width: 0, height: 0)); let b = Double(v()) ?? -1
            check(abs(b - wanted) < 0.16, "\(name): スライダーの \(at) の所を押すと \(b)(見込み \(wanted))") } } else { check(false, "\(name): スライダーが見つからない") }
    r.go(5); if let e = r.parts().first(where: { $0.0.hasPrefix("AXPopUpButton") }) { click(frame(e.1)); let open = all(r.ax).contains { text($0, "AXRole") == "AXMenu" && frame($0).height > 20 && frame($0).minY > 25 }; let f = frame(e.1)
        sh("screencapture -x 'ui/menu-\(name).png'"); check(open, "\(name): メニューを押すと開く，枠 \(f)"); post(53, [], r.pid) } else { check(false, "\(name): メニューが見つからない") }
    r.go(8); if let b = r.find("候補の選択") { click(b) }; check(r.title.contains("ツリー表示"), "\(name): 章のカードを押すと，その章へ移る(\(r.title))")
}
mouse("入る画面")
for (w, h) in [(1024, 576), (960, 540), (800, 600)] { guard mode(w, h) else { continue }; r.inside("開いたまま \(w)x\(h)"); check(r.scale < 1, "縮めた"); compare("\(w)x\(h)"); mouse("\(w)x\(h)") }
_ = mode(start.0, start.1); r.inside("元の画面に戻す"); check(r.scale == 1, "元の大きさに戻る"); compare("元の画面")
_ = mode(1280, 720); let before = r.frameNow; r.inside("1280x720"); check(r.scale == 1 && before.size == CGSize(width: 900, height: 600), "1280x720 では縮めない")
r.stop()
_ = mode(1024, 576); dock(48, hidden: true)
let q = Run(); q.inside("小さい画面で開く Dock なし"); let hidden = q.scale
dock(48); q.inside("開いたまま Dock を出す"); check(q.scale < hidden, "Dock の分も縮める"); q.stop()
let z = Run(); z.inside("小さい画面で開く Dock あり"); z.stop()
_ = mode(start.0, start.1)
print("失敗 \(failures)")
