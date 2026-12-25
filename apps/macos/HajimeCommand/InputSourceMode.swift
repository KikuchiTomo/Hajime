import Carbon
import Foundation
import HajimeApplication
import HajimeDomain

/// 入力モードを，OS の入力ソースとして読み，切り替える．
/// 切り替えるのは，Hajime IME を使っているときだけ．ほかの入力ソースを使っているときに，Hajime IME へは切り替えない
struct InputSourceMode: InputModeControl {
    let app: InstalledApp
    /// 切り替わるのを待つ時間と，確かめる間隔(秒)
    let timeout: TimeInterval
    let poll: TimeInterval

    func currentMode() throws(ControlFailure) -> InputMode {
        guard app.isRunning else { throw .notRunning }
        guard let mode = selectedMode() else { throw .notActive }
        return mode
    }

    func setMode(_ mode: InputMode) throws(ControlFailure) {
        guard try currentMode() != mode else { return }
        guard let source = source(of: mode), TISSelectInputSource(source) == noErr else { throw .failed }
        // 続けて送られるキーが前のモードで扱われないよう，切り替わったのを確かめてから終わる
        let deadline = ContinuousClock.now + .seconds(timeout)
        while selectedMode() != mode {
            guard ContinuousClock.now < deadline else { throw .failed }
            // 入力ソースが変わった知らせは，メインスレッドの RunLoop で届く
            RunLoop.current.run(until: Date(timeIntervalSinceNow: poll))
            Thread.sleep(forTimeInterval: poll)
        }
    }

    /// 今の入力ソースが Hajime IME の入力モードなら，そのモード
    private func selectedMode() -> InputMode? {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(current, kTISPropertyInputSourceID) else { return nil }
        let id = Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
        return [InputMode.japanese, .direct].first { self.id(of: $0) == id }
    }

    /// 有効にしてある入力ソースだけを探す
    private func source(of mode: InputMode) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: id(of: mode)] as CFDictionary
        return (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource])?.first
    }

    private func id(of mode: InputMode) -> String {
        switch mode {
        case .japanese: InputModeID.japanese(of: app.identifier)
        case .direct: InputModeID.direct(of: app.identifier)
        }
    }
}
