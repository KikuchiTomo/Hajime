// 確認用: 画面いっぱいの鮮やかな色の窓を，ふつうの高さに出す(初期設定の窓が透けるかを見るため)
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
print("透明度を下げる:", NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency); fflush(stdout)
let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
window.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 0.6, alpha: 1)
window.level = .normal
window.orderFrontRegardless()
app.run()
