import AppKit
// 使い方: sender <受け手のアプリ> <args|env|url|file>
let app = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PROBE_APP"] ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Receiver.app").path)
let kind = CommandLine.arguments.dropFirst().first ?? "args"
let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.addsToRecentItems = false
let done: (NSRunningApplication?, Error?) -> Void = { running, error in print(kind, "sandbox", ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? "none", running != nil, String(describing: error)); exit(error == nil ? 0 : 1) }
DispatchQueue.main.async {
    switch kind {
    case "env": c.environment = ["HAJIME_PROBE": "auto"]; NSWorkspace.shared.openApplication(at: app, configuration: c, completionHandler: done)
    case "url": NSWorkspace.shared.open([URL(string: "hajime-probe:auto")!], withApplicationAt: app, configuration: c, completionHandler: done)
    case "file": NSWorkspace.shared.open([Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/auto.check")], withApplicationAt: app, configuration: c, completionHandler: done)
    default: c.arguments = ["--auto-check-update"]; NSWorkspace.shared.openApplication(at: app, configuration: c, completionHandler: done)
    }
}
RunLoop.main.run(until: Date().addingTimeInterval(20)); print(kind, "timeout"); exit(2)
