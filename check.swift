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
func frame(_ e: AXUIElement) -> CGRect { var p = CGPoint.zero, z = CGSize.zero
    if let v = attribute(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }; if let v = attribute(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &z) }; return CGRect(origin: p, size: z) }
func quick(_ code: CGKeyCode, _ flags: CGEventFlags = []) { for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!; e.flags = flags; e.postToPid(pid) }; pause(0.12) }
func settingsFiles() -> [String: Data] { var out: [String: Data] = [:]
    let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    for dir in (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] where dir.lastPathComponent.contains("haji") {
        for name in ["settings.json", "sync-state.json", "usage.json"] { if let d = try? Data(contentsOf: dir.appendingPathComponent(name)) { out[dir.lastPathComponent + "/" + name] = d } } }
    return out }
func click(_ p: CGPoint) { for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); pause(0.012) } }
/// 見本の範囲(左の 440 pt．閉じるボタンの帯は除く)を格子で押す
func clickStage(step: CGFloat) -> Int { guard let w = wizard() else { return 0 }; let r = frame(w); var n = 0
    for y in stride(from: r.minY + 60, to: r.maxY - 10, by: step) { for x in stride(from: r.minX + 12, to: r.minX + 430, by: step) { click(CGPoint(x: x, y: y)); n += 1 } }; return n }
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
// 全ページ: Tab を 1 周ほど押して，見本(左の 440 pt)の中に移らないか．見本の文が 2 つ読めるか
guard let w0 = about(), let redo = named(w0, "初期設定をやり直す") else { print("否 やり直せません"); print("失敗 1"); exit(1) }
AXUIElementPerformAction(redo, "AXPress" as CFString); pause(2); NSRunningApplication(processIdentifier: pid)?.activate(); pause(1)
var inside = 0, unread = 0, stuck = 0
var changed = 0, clicks = 0
print("設定のファイル: \(settingsFiles().map { "\($0.key) \($0.value.count)" }.sorted())")
for page in 1...75 {
    guard let w = wizard() else { failures += 1; print("否 \(page) ページ目でウィザードが見つかりません"); break }
    pause(0.8); let left = frame(w).minX, title = heading(); var hits: Set<String> = [], landed: Set<String> = []
    for _ in 0..<14 { quick(48); if let f = attribute(app, "AXFocusedUIElement") { let e = f as! AXUIElement, r = frame(e); if text(e, "AXRole") != "AXWindow" { if r.midX < left + 440 || ["AXGroup", "AXOutline", "AXScrollBar", "AXUnknown", "AXScrollArea"].contains(text(e, "AXRole")) { hits.insert(line(e)) } else { landed.insert(line(e)) } } } }
    let read = all(w).filter { text($0, "AXRole") == "AXStaticText" && frame($0).midX < left + 440 }.map { text($0, "AXValue") }
    if page < 75, !landed.contains(where: { $0.contains("名=次へ") }) { stuck += 1; print("否 \(page) \(title): Tab で「次へ」に着かない \(landed.sorted()) \(hits.sorted())") }
    if page == 8 { print("  完了のページで移る先: \(landed.sorted())"); var back: [String] = []; for _ in 0..<14 { for d in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: d)!; e.flags = .maskShift; e.postToPid(pid) }; pause(0.15); back.append(focused()) }; print("  Shift+Tab: \(back)"); if back.contains(where: { $0.hasPrefix("AXGroup") || $0.hasPrefix("AXOutline") }) || Set(back).count < 10 { stuck += 1; print("否 Shift+Tab で見本に入るか，止まる") } }
    if !hits.isEmpty { inside += 1; print("否 \(page) \(title): 見本の中に移る \(hits.sorted())") }
    if read.count < 2 || read.contains("") { unread += 1; print("注 \(page) \(title): 見本の文 \(read)") }
    if [1, 8, 9, 50, 59].contains(page) { print("  例 \(page) \(title): 移る先 \(landed.count)，見本の文 \(read)"); shot("page-\(page)") }
    let before = settingsFiles()
    if page == 8 { quick(33, .maskCommand); pause(0.6); quick(30, .maskCommand); clicks += clickStage(step: 14); pause(0.5); clicks += clickStage(step: 9)
        for _ in 0..<40 { quick(48); if let f = attribute(app, "AXFocusedUIElement"), frame(f as! AXUIElement).midX < left + 440 { quick(49) } } }
    else { clicks += clickStage(step: 40) }
    pause(0.3); let after = settingsFiles()
    if before != after { changed += 1; print("否 \(page) \(title): 見本を押したら，設定のファイルが変わった \(after.keys.filter { before[$0] != after[$0] })") }
    if heading() != title { print("注 \(page) \(title): 押したあと \(heading())") }
    if page == 75 { break }
    quick(30, .maskCommand); pause(0.3)
}
print("見本を押した回数 \(clicks)，設定が変わったページ \(changed)"); if changed > 0 || clicks < 5000 { failures += 1 }
// この確かめが変化に気づけるか: 右側の本物のスイッチをマウスで押す
if let w = wizard() { for _ in 0..<6 { quick(33, .maskCommand); pause(0.4) }
    for _ in 0..<40 { let left = frame(w).minX; if let t = all(w).first(where: { ["AXCheckBox", "AXSwitch"].contains(text($0, "AXRole")) && frame($0).midX > left + 440 }) {
        let b = settingsFiles(), r = frame(t); click(CGPoint(x: r.midX, y: r.midY)); pause(1); let ok = settingsFiles() != b
        print("\(ok ? "合" : "否") 右側の本物のスイッチを押すと，設定のファイルが変わる: \(heading())"); if !ok { failures += 1 }; break }
        quick(33, .maskCommand); pause(0.4) } }
print("見本の中に移るページ \(inside)，見本の文が足りないページ \(unread)"); if inside > 0 || stuck > 0 { failures += 1 }; print("Tab で止まるページ \(stuck)")
print("失敗 \(failures)")
exit(failures == 0 ? 0 : 1)
