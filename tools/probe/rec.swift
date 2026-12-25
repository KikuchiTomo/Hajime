// 確認用: 画面に出たコマの時刻を記録し，同時に録画する．使い方: rec <秒> <録画.mov> <時刻.txt>
import AppKit
import ScreenCaptureKit
import AVFoundation
setvbuf(stdout, nil, _IONBF, 0)
final class Watch: NSObject, SCStreamOutput, SCStreamDelegate, SCRecordingOutputDelegate {
    var times: [Double] = []
    var base = mach_timebase_info_data_t()
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, raw == SCFrameStatus.complete.rawValue, let t = info[.displayTime] as? UInt64 else { return }
        times.append(Double(t) * Double(base.numer) / Double(base.denom) / 1e6)
    }
    func stream(_ s: SCStream, didStopWithError e: Error) { print("止まった \(e)") }
    func recordingOutput(_ r: SCRecordingOutput, didFailWithError e: Error) { print("録画の失敗 \(e)") }
}
let a = CommandLine.arguments
let watch = Watch(); mach_timebase_info(&watch.base)
let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
let display = content.displays[0]
let mode = CGDisplayCopyDisplayMode(display.displayID)!
print("画面 \(mode.width)x\(mode.height) 点，\(mode.pixelWidth)x\(mode.pixelHeight) ピクセル，\(mode.refreshRate) Hz")
let c = SCStreamConfiguration()
c.width = mode.pixelWidth; c.height = mode.pixelHeight; c.minimumFrameInterval = CMTime(value: 1, timescale: 120); c.queueDepth = 8; c.showsCursor = false
let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: c, delegate: watch)
try stream.addStreamOutput(watch, type: .screen, sampleHandlerQueue: DispatchQueue(label: "rec"))
if a[2] != "-" {
    let r = SCRecordingOutputConfiguration(); r.outputURL = URL(fileURLWithPath: a[2]); r.outputFileType = .mov
    try stream.addRecordingOutput(SCRecordingOutput(configuration: r, delegate: watch))
}
try await stream.startCapture()
try await Task.sleep(for: .seconds(Double(a[1])!))
try await stream.stopCapture()
try await Task.sleep(for: .seconds(2))
try watch.times.map { String(format: "%.3f", $0) }.joined(separator: "\n").write(toFile: a[3], atomically: true, encoding: .utf8)
print("コマ \(watch.times.count)")
