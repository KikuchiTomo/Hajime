import AppKit
let s = NSScreen.screens[0], v = s.visibleFrame
print(s.frame.width, s.frame.height, v.minX, s.frame.height - v.maxY, v.width, v.height)
