import Foundation
import HajimeDomain

/// 合議に使うモデル 1 種類の，読み込み・選び直し・解放．大きさの違うファイルのうち，同時に読むのは 1 つだけにする(メモリを抑えるため)．
/// どのモデルかは知らず，ファイルの名前と，読み込み方だけを受け取る
@MainActor
final class ConversionModelSlot {
    /// 確かめ済みのファイル．name は大きさなどの名前
    struct File {
        var name: String
        var url: URL
    }

    /// 待たずに使えるか
    enum Readiness {
        case ready(any ConversionModel)
        /// 裏で読んでいる
        case loading(ConversionModelLoad)
        /// 使わないか，モデルが無いか，読めない
        case unavailable
    }

    /// モデルの種類の名前(読めなかったことを知らせるのに使う)
    private let label: String
    private let files: [File]
    /// ファイルを読むもの．テストで，読めないことを起こすために替える
    private let load: @Sendable (URL) throws -> any ConversionModel
    private let now: () -> ContinuousClock.Instant
    /// モデルを読めなかったときに，種類と理由を渡す
    var onFailure: ((_ model: String, _ reason: String) -> Void)?

    /// 使うファイルの名前．先頭から，使えるものを使う．空なら使わない
    private(set) var order: [String]
    /// 今読んでいるモデルと，そのファイルの名前
    private var loaded: (name: String, model: any ConversionModel)? {
        didSet { generation += 1 }
    }
    /// 読み込んだモデルを替えた(解放した)回数．合議の途中の手順が，前に読んだモデルのものかを見分ける
    private(set) var generation = 0
    /// 読めなかったファイルと，最後に失敗した時刻．メモリ不足のように一時的な理由のこともあるので，DefaultSettings.modelRetryDelay たったら，
    /// 次に要るときに読み直す(そのあいだは，次の順のファイルを使う)．読めたか，選び直したら消す
    private var failures: [String: ContinuousClock.Instant] = [:]
    /// 裏で読んでいるもの．読み終えたら受け取って loaded に移す
    private var loading: ConversionModelLoad?

    init(label: String, files: [File], order: [String], now: @escaping () -> ContinuousClock.Instant, load: @escaping @Sendable (URL) throws -> any ConversionModel) {
        self.label = label
        self.files = files
        self.order = order
        self.now = now
        self.load = load
    }

    var isEmpty: Bool { files.isEmpty }
    var hasFailures: Bool { !failures.isEmpty }
    /// 読み込んでいるファイルの名前
    var loadedName: String? { loaded?.name }

    func has(_ name: String) -> Bool { files.contains { $0.name == name } }

    /// 使うファイル．選んだものが無いか，少し前に読めなかったなら，次の順のもの．使わないときと，どれも使えないときは nil
    var resolvedName: String? { order.first { has($0) && !hasFailedRecently($0) } }

    /// 使う順を選び直す．使わなくなったモデルは手放し，前に読めなかったファイルももう一度試す
    func choose(_ order: [String]) {
        self.order = order
        failures = [:]
        if loaded?.name != resolvedName { loaded = nil }
        if loading?.name != resolvedName { loading = nil }
    }

    /// 読み込んでいるモデルを手放す．次に要るときに読み直す
    func unload() { loaded = nil }

    /// モデル．読み終わるまで待つ．使わないとき，ファイルが無いとき，読めなかったときは nil
    func model() -> (any ConversionModel)? {
        // 読めなかったファイルは resolvedName から外れるので，次の順のものを読むか，どれも読めずに終わる
        while let name = resolvedName {
            if let loaded, loaded.name == name { return loaded.model }
            guard let load = load(of: name) else { return nil }
            // 裏で読み始めていれば終わるのを待ち，そうでなければここで読む(二重に読まない)
            load.run()
            if let model = receive(load) { return model }
        }
        return nil
    }

    /// 読んであるモデルを返す．読んでいなければ，待たずに裏で読み始める．
    /// 読むのに数十ミリ秒かかるので，キーや wake の返事を待たせる所では，model() でなくこちらを使う(起動したあとと，手放したあとの最初の文で要る)
    func ready() -> Readiness {
        while let name = resolvedName {
            if let loaded, loaded.name == name { return .ready(loaded.model) }
            let isNew = loading?.name != name
            guard let load = load(of: name) else { return .unavailable }
            guard load.isFinished else {
                if isNew { start(load) }
                return .loading(load)
            }
            if let model = receive(load) { return .ready(model) }
        }
        return .unavailable
    }

    private func hasFailedRecently(_ name: String) -> Bool {
        failures[name].map { now() - $0 < .seconds(DefaultSettings.modelRetryDelay) } ?? false
    }

    /// そのファイルを読む仕事．読んでいる途中のものがあればそれを返す．前に読んだものと違えば，前のものを捨ててから読む．
    /// 前に読めなかったファイルを読み直すときは，今使えているものを，読めるまで捨てない
    private func load(of name: String) -> ConversionModelLoad? {
        if let loading, loading.name == name { return loading }
        if failures[name] == nil { loaded = nil }
        guard let file = files.first(where: { $0.name == name }), !hasFailedRecently(name) else { return nil }
        let made = ConversionModelLoad(name: name, url: file.url, load: load)
        loading = made
        return made
    }

    private func start(_ load: ConversionModelLoad) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            load.run()
            // 次に聞かれなくても受け取る(使わないまま時間がたったら手放せるように)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.loading === load else { return }
                    _ = self.receive(load)
                }
            }
        }
    }

    /// 読み終えた結果を受け取る．読めなかったら，時刻を覚えて知らせ，nil を返す
    private func receive(_ load: ConversionModelLoad) -> (any ConversionModel)? {
        loading = nil
        do {
            let model = try load.result().model
            failures[load.name] = nil
            loaded = (load.name, model)
            return model
        } catch {
            failures[load.name] = now()
            onFailure?("\(label)(\(load.name))", "\(error)")
            return nil
        }
    }
}

/// モデルを読む仕事．run を呼んだスレッドで 1 度だけ読み，ほかから呼んだときは読み終わるまで待つ
final class ConversionModelLoad: @unchecked Sendable {
    let name: String
    private let url: URL
    private let load: @Sendable (URL) throws -> any ConversionModel
    /// 読んでいるあいだ持つ鍵
    private let running = NSLock()
    /// stored だけを守る鍵(isFinished を待たせないため，running と分ける)
    private let lock = NSLock()
    private var stored: Result<ConversionModelBox, any Error>?

    init(name: String, url: URL, load: @escaping @Sendable (URL) throws -> any ConversionModel) {
        self.name = name
        self.url = url
        self.load = load
    }

    var isFinished: Bool { lock.withLock { stored != nil } }

    func run() { _ = finished() }

    /// 読んだモデル．まだなら読み終わるまで待つ
    func result() throws -> ConversionModelBox { try finished().get() }

    private func finished() -> Result<ConversionModelBox, any Error> {
        running.withLock {
            if let stored = lock.withLock({ stored }) { return stored }
            let made = Result { ConversionModelBox(model: try load(url)) }
            lock.withLock { stored = made }
            return made
        }
    }
}
