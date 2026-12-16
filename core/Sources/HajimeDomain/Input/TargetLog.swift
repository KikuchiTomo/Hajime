/// 入力先の種類．入力先を移したときに Windows の DLL が知らせる．入力内容(文字・読み・候補)は含まない．
///
/// ゲームなどで不具合が起きたときに，利用者が設定の画面から写して報告できるようにする．
/// ウィンドウのクラス名はゲームを見分ける手がかりにも使う(GameDetector)
public struct TargetRecord: Sendable, Equatable {
    /// アプリの識別子(Windows は実行ファイルの名前)
    public var application: String?
    /// 前面のウィンドウのクラス名
    public var windowClass: String?
    /// 入力先の文脈があるか
    public var hasContext: Bool
    /// 文脈がキーボードを無効にしているか
    public var keyboardDisabled: Bool
    /// 文脈が空か
    public var emptyContext: Bool
    /// 文脈の状態の旗(TS_SD_*)．読めなければ nil
    public var dynamicFlags: UInt32?
    /// 文脈の作りの旗(TS_SS_*)．読めなければ nil
    public var staticFlags: UInt32?
    /// アプリがスレッドを有効にしたときの旗(TF_TMF_*)．読めなければ nil
    public var activeFlags: UInt32?
    /// 前面のウィンドウが排他のフルスクリーンか．読めなければ nil(ゲームを見分ける手がかり．GameDetector)
    public var exclusiveFullScreen: Bool?

    public init(application: String?, windowClass: String?, hasContext: Bool, keyboardDisabled: Bool, emptyContext: Bool,
                dynamicFlags: UInt32? = nil, staticFlags: UInt32? = nil, activeFlags: UInt32? = nil,
                exclusiveFullScreen: Bool? = nil) {
        self.application = application
        self.windowClass = windowClass
        self.hasContext = hasContext
        self.keyboardDisabled = keyboardDisabled
        self.emptyContext = emptyContext
        self.dynamicFlags = dynamicFlags
        self.staticFlags = staticFlags
        self.activeFlags = activeFlags
        self.exclusiveFullScreen = exclusiveFullScreen
    }

    /// 受け取ってよいクラス名か．空・長すぎる・制御文字を含むものは断る
    public static func isValidWindowClass(_ name: String) -> Bool {
        !name.isEmpty && name.utf16.count <= DefaultSettings.maximumWindowClassLength
            && !name.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format }
    }
}

/// 直近の入力先の種類の記録．メモリーにだけ置き，ファイルには書かない(アプリごとのモードの記憶 AppModeMemory と同じ扱い)
public struct TargetLog: Sendable, Equatable {
    /// 古いものから新しいものの順
    public private(set) var records: [TargetRecord] = []
    private let limit: Int

    public init(limit: Int = DefaultSettings.maximumTargetRecords) {
        self.limit = max(limit, 0)
    }

    /// 入力先を記録する．同じ内容がもうあれば，いちばん新しい位置に移す．上限を超えた分は古いものから捨てる
    public mutating func record(_ record: TargetRecord) {
        records.removeAll { $0 == record }
        records.append(record)
        if records.count > limit { records.removeFirst(records.count - limit) }
    }
}
