import Foundation
#if canImport(os)
import os
#endif
import HajimeApplication
import HajimeDomain

/// 設定を JSON のファイルに保存する．ファイルは本人だけが読み書きできる権限で作る(docs/dev/SECURITY-MODEL.md)．
@MainActor
public final class FileSettingsStore: SettingsStoring, SettingsObserving {
    public enum StoreError: Error, Equatable {
        case fileTooLarge(bytes: Int)
        /// 設定のファイルが今は開けない(ほかのプログラムが開いているなど)
        case fileUnavailable
    }

    private let fileURL: URL
    private let reader: StoredFile.Reader
    /// 起動したときに開けず，まだ読めていないファイルがあるか．読めるまでは上書きしない
    public private(set) var awaitsFile = false
    public private(set) var current: Settings
    private var observers: [(Settings) -> Void] = []

    /// 読めないファイル・壊れたファイルのときは既定値で始める．入力を止めないため．
    /// 読めなかったファイルは脇に置き，既定値で上書きして利用者の設定とユーザー辞書を消さないようにする
    public convenience init(fileURL: URL) {
        self.init(fileURL: fileURL, reader: { try ProtectedFile.read(from: $0, maximumBytes: $1) })
    }

    init(fileURL: URL, reader: @escaping StoredFile.Reader) {
        self.fileURL = fileURL
        self.reader = reader
        self.current = DefaultSettings.settings
        switch StoredFile.read(fileURL, maximumBytes: DefaultSettings.maximumSettingsFileBytes, using: reader) {
        case .missing: break
        // 今は開けないだけなら，脇に置かずに既定値で始め，読めたときに(reload か，次に変えるとき)その設定にする
        case .unavailable: awaitsFile = true
        case .invalid: setAside()
        case .data(let data):
            if let settings = try? SettingsCoding.decode(data) { current = settings } else { setAside() }
        }
    }

    /// 起動したときに設定のファイルが無ければ，使い始めの設定を決めてファイルに書く．起動のときに 1 度，学習のデータの場所を作る前に呼ぶ．
    /// - 前から使っている人(学習のデータがある): 設定を 1 度も保存していなかった人．既定を変えても動きが変わらないよう，前の既定にする
    /// - 初めて使う人: 今の既定にする．ここで書いておくので，次に起動したときに前から使っている人と取り違えない
    /// - 壊れていて脇に置いたとき: 元の設定が分からないので，今の既定にする
    ///
    /// 今は開けないだけのファイルがあるときは何もしない
    public func prepareFirstUse(hasUsedBefore: Bool) {
        guard !awaitsFile, !FileManager.default.fileExists(atPath: fileURL.path) else { return }
        if hasUsedBefore, setAsideFile == nil { current = SettingsSchema.settingsForReturningUser() }
        // 書けなくても，この起動ではその設定で動く
        guard let data = try? SettingsCoding.encode(current) else { return }
        try? ProtectedFile.write(data, to: fileURL)
    }

    /// ファイルはあるが読めない．脇に置いたことを記録し，設定の画面で一度知らせる(ファイルの中身はログに出さない)
    private func setAside() {
        setAsideFile = ProtectedFile.setAside(fileURL)
        #if canImport(os)
        Logger(subsystem: "men.haji.inputmethod", category: "settings")
            .notice("読めなかった設定のファイルを脇に置きました: \(self.setAsideFile?.lastPathComponent ?? "-", privacy: .public)")
        #endif
    }

    /// 起動したときに読めず，脇に置いた設定のファイル．無ければ nil
    public private(set) var setAsideFile: URL?

    public func reload() {
        guard let data = try? reader(fileURL, DefaultSettings.maximumSettingsFileBytes), var next = try? SettingsCoding.decode(data) else { return }
        awaitsFile = false
        // 学習の一時停止はファイルに書かない実行中だけの状態なので，ファイルを読み直しても残す
        next.learningPaused = current.learningPaused
        guard next != current else { return }
        current = next
        observers.forEach { $0(next) }
    }

    public func update(_ change: (inout Settings) -> Void) throws {
        if awaitsFile {
            // 起動したときに開けなかったファイルを先に読む．まだ開けなければ，既定値で上書きせずに断る
            reload()
            if awaitsFile {
                switch StoredFile.read(fileURL, maximumBytes: DefaultSettings.maximumSettingsFileBytes, using: reader) {
                case .unavailable: throw StoreError.fileUnavailable
                case .missing: break
                case .invalid, .data: setAside()
                }
                awaitsFile = false
            }
        }
        var next = current
        change(&next)
        guard next != current else { return }
        // 一時停止だけが変わったときは，ファイルを書かない(実行中だけの状態)
        var persisted = next
        persisted.learningPaused = current.learningPaused
        if persisted == current {
            current = next
            observers.forEach { $0(next) }
            return
        }
        let data = try SettingsCoding.encode(next)
        // 上限を超えるファイルは次に読めないので，書く前に断る
        guard data.count <= DefaultSettings.maximumSettingsFileBytes else { throw StoreError.fileTooLarge(bytes: data.count) }
        try ProtectedFile.write(data, to: fileURL)
        current = next
        observers.forEach { $0(next) }
    }

    /// 設定が変わるたびに呼ばれる処理を足す．エンジンや設定の画面を新しい設定に合わせるのに使う
    public func observe(_ handler: @escaping (Settings) -> Void) {
        observers.append(handler)
    }
}
