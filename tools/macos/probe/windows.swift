import AppKit
// 使い方: windows <アプリの名前の一部>  出ているウィンドウの数と，動いているかを出す
let name = CommandLine.arguments[1]
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let mine = list.filter { ($0[kCGWindowOwnerName as String] as? String ?? "").contains(name) }
let running = NSWorkspace.shared.runningApplications.filter { ($0.localizedName ?? "").contains(name) }
print("ウィンドウ \(mine.count) 個 / 動いている \(running.count) 個", mine.map { ($0[kCGWindowBounds as String] as? [String: Any]).map { "\($0["Width"]!)x\($0["Height"]!)" } ?? "" })
