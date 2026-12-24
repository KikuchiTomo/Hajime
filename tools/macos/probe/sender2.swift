import AppKit
// 使い方: Sender <default|args|URL>   サンドボックスの中から，本物の更新用のアプリに頼む
let app = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Hajime IME Updater.app")
let kind = CommandLine.arguments[1]
for path in ["/Library/Application Support/haji.men/IME/install-id", "/Library/Preferences/men.haji.probe.Sender.plist", "/Library/Input Methods/hajime-install-id", "/Users/Shared/hajime-install-id"] { print("読めるか", path, (try? String(contentsOfFile: path, encoding: .utf8)) != nil) }
print("any user の設定", UserDefaults.standard.string(forKey: "InstallId") ?? "nil")
let c = NSWorkspace.OpenConfiguration(); c.addsToRecentItems = false; c.activates = kind.hasSuffix(":check")
let done: (NSRunningApplication?, Error?) -> Void = { _, error in print(kind, "失敗:", String(describing: error)); exit(0) }
DispatchQueue.main.async {
    if kind == "default" || kind == "args" { if kind == "args" { c.arguments = ["--auto-check-update"] }; NSWorkspace.shared.openApplication(at: app, configuration: c, completionHandler: done) }
    else { NSWorkspace.shared.open([URL(string: kind)!], withApplicationAt: app, configuration: c, completionHandler: done) }
}
RunLoop.main.run(until: Date().addingTimeInterval(20)); print("timeout")
