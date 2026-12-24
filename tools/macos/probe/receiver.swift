import AppKit
final class Delegate: NSObject, NSApplicationDelegate {
    var urls: [String] = []
    func applicationWillFinishLaunching(_ n: Notification) { log("will") }
    func application(_ application: NSApplication, open urls: [URL]) { self.urls += urls.map(\.absoluteString); log("open") }
    func applicationDidFinishLaunching(_ n: Notification) {
        log("did default=\(n.userInfo?[NSApplication.launchIsDefaultUserInfoKey] ?? "nil")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.log("end"); NSApp.terminate(nil) }
    }
    func log(_ stage: String) {
        let line = "\(stage) args=\(CommandLine.arguments.dropFirst()) env=\(ProcessInfo.processInfo.environment["HAJIME_PROBE"] ?? "-") urls=\(urls)\n"
        let path = "/tmp/hajime-probe.log"
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    }
}
let delegate = Delegate(); NSApplication.shared.setActivationPolicy(.accessory); NSApplication.shared.delegate = delegate; NSApplication.shared.run()
