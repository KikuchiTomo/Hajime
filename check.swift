// CI の枝だけ: 起動したアプリを，読み上げと同じアクセシビリティの情報とキーボードで動かして確かめる
import AppKit
import ApplicationServices
setvbuf(stdout, nil, _IONBF, 0)
let pid = pid_t(CommandLine.arguments[1])!
print("アクセシビリティの許可: \(AXIsProcessTrusted())")
let app = AXUIElementCreateApplication(pid)
func attribute(_ e: AXUIElement, _ n: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil }
func text(_ e: AXUIElement, _ n: String) -> String { attribute(e, n).map { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue ?? "" } ?? "" }
func children(_ e: AXUIElement) -> [AXUIElement] { (attribute(e, "AXChildren") as? [AXUIElement]) ?? [] }
func all(_ e: AXUIElement, _ depth: Int = 0) -> [AXUIElement] { depth > 40 ? [] : [e] + children(e).flatMap { all($0, depth + 1) } }
func windows() -> [AXUIElement] { (attribute(app, "AXWindows") as? [AXUIElement]) ?? [] }
func line(_ e: AXUIElement) -> String {
    let parts = [("題", "AXTitle"), ("名", "AXDescription"), ("値", "AXValue"), ("補", "AXHelp")].compactMap { k, n in let t = text(e, n); return t.isEmpty ? nil : "\(k)=\(t)" }
    return text(e, "AXRole") + " " + parts.joined(separator: " | ")
}
func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
func wizard() -> AXUIElement? { windows().first { all($0).contains { ["次へ", "使用を開始"].contains(text($0, "AXTitle")) || ["次へ", "使用を開始"].contains(text($0, "AXDescription")) } } }
func named(_ e: AXUIElement, _ name: String, role: String = "AXButton") -> AXUIElement? {
    all(e).first { text($0, "AXRole") == role && (text($0, "AXTitle") == name || text($0, "AXDescription") == name || text($0, "AXDescription").hasPrefix(name)) }
}
func heading() -> String {
    guard let w = wizard() else { return "(ウィザードなし)" }
    let e = all(w); let h = e.first { text($0, "AXRole") == "AXHeading" }.map { text($0, "AXTitle") + text($0, "AXValue") + text($0, "AXDescription") }
    let n = e.map { text($0, "AXDescription") + text($0, "AXValue") }.first { $0.range(of: #"\d+ / \d+$"#, options: .regularExpression) != nil } ?? ""
    return "[\(n)] \(h ?? "(見出しなし)")"
}
func dump(_ name: String) { print("--- \(name) \(heading())"); if let w = wizard() { for e in all(w) { let l = line(e); if l.contains("=") { print("    " + l) } } } }
func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
    for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!; e.flags = flags; e.postToPid(pid); pause(0.03) }
    pause(0.7)
}
func focused() -> String { guard let f = attribute(app, "AXFocusedUIElement") else { return "なし" }; return line(f as! AXUIElement) }
func shot(_ n: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "ui/\(n).png"]; try? p.run(); p.waitUntilExit() }
var failures = 0
func expect(_ name: String, _ wanted: String) { let h = heading(); let ok = h.contains(wanted); if !ok { failures += 1 }; print("\(ok ? "合" : "否") \(name): \(h)(期待 \(wanted))") }

for _ in 0..<60 where wizard() == nil { pause(1) }
print("ウィンドウ: \(windows().map { text($0, "AXTitle") })")
NSRunningApplication(processIdentifier: pid)?.activate(); wizard().map { _ = AXUIElementPerformAction($0, "AXRaise" as CFString) }; pause(1)
expect("初めての起動で開くページ", "Hajime IME の初期設定"); shot("1-first"); dump("1 ページ目")
print("=== Tab で移る順(1 ページ目)"); for i in 0..<10 { key(48); print("  \(i + 1): \(focused())") }
key(36); expect("Enter で次へ", "入力モードの切り替え")
key(33, .maskCommand); expect("⌘[ で戻る", "Hajime IME の初期設定")
key(30, .maskCommand); expect("⌘] で次へ", "入力モードの切り替え")
for _ in 0..<2 { key(36) }; expect("Enter で 4 ページ目", "ライブ変換"); dump("ライブ変換")
print("=== Tab で移る順(ライブ変換)"); for i in 0..<10 { key(48); print("  \(i + 1): \(focused())") }
for _ in 0..<4 { key(30, .maskCommand) }; expect("⌘] で 8 ページ目", "基本の設定の完了"); pause(2); shot("2-ready"); dump("基本の設定の完了")
print("=== Tab で移る順(完了．見本は本物の設定画面)"); for i in 0..<16 { key(48); print("  \(i + 1): \(focused())") }
key(30, .maskCommand); expect("8 ページ目の次", "「ん」の入力"); dump("「ん」の入力")
key(13, .maskCommand); pause(1); print("\(wizard() == nil ? "合" : "否") ⌘W で閉じる"); if wizard() != nil { failures += 1 }

func about() -> AXUIElement? {
    guard let w = windows().first(where: { w in all(w).contains { text($0, "AXValue") == "情報" || text($0, "AXTitle") == "情報" } }) else { return nil }
    if named(w, "機能の紹介を表示") == nil, let row = all(w).first(where: { text($0, "AXRole") == "AXRow" && all($0).contains { text($0, "AXValue") == "情報" || text($0, "AXDescription") == "情報" } }) {
        AXUIElementSetAttributeValue(row, "AXSelected" as CFString, kCFBooleanTrue); pause(2)
    }
    return w
}
func press(_ name: String, _ wanted: String) {
    guard let w = about(), let b = named(w, name) else { failures += 1; print("否 設定の「情報」に「\(name)」が見つかりません．ウィンドウ: \(windows().map { text($0, "AXTitle") })"); return }
    AXUIElementPerformAction(b, "AXPress" as CFString); pause(2); expect("設定の「情報」の「\(name)」", wanted); shot("about-\(wanted.prefix(4))")
    NSRunningApplication(processIdentifier: pid)?.activate(); key(13, .maskCommand); pause(1)
}
press("初期設定をやり直す", "Hajime IME の初期設定")
press("機能の紹介を表示", "「ん」の入力")
print("失敗 \(failures)")
exit(failures == 0 ? 0 : 1)
