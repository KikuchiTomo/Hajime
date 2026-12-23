/// 機能の紹介の実演を写すカメラ．候補のウィンドウが出ていないあいだは打つ文に寄り，出たら文とウィンドウを一かたまりにして収める．
/// ウィンドウが閉じたあとに，小さい文だけが残らないようにするため．
/// 次の変換がすぐ続くときは寄り直さず，最後の結果だけを大きく見せる(Rust の wizard::camera と同じ式と数)
public struct StageCamera: Sendable, Equatable {
    /// コマに何が写っているか
    public enum Shot: Sendable, Equatable {
        /// 打つ文だけ(文の範囲)．文が無ければ nil
        case line(StageRect?)
        /// 文と候補のウィンドウ(両方を合わせた範囲)
        case window(StageRect)
        /// 絵．決まった場所に描く
        case drawing

        fileprivate var kind: Int {
            switch self {
            case .line: 0
            case .window: 1
            case .drawing: 2
            }
        }

        fileprivate var bounds: StageRect? {
            switch self {
            case .line(let bounds): bounds
            case .window(let bounds): bounds
            case .drawing: nil
            }
        }
    }

    /// 実演の座標から窓の座標への移し方(窓 = 実演 × scale + (x, y))
    public var scale: Double
    public var x: Double
    public var y: Double

    public init(scale: Double, x: Double, y: Double) {
        self.scale = scale
        self.x = x
        self.y = y
    }

    /// 動く長さ(ミリ秒)
    public static let length = 560.0
    /// ウィンドウのコマに挟まれた，文だけの場面がこれより短ければ，寄り直さない(ミリ秒)
    private static let pause = 3200.0
    /// 文に寄ったときの，文の上下の真ん中
    private static let lineMiddle = 282.0
    /// 文に寄る倍率と，ウィンドウを収める倍率の上限
    private static let lineLargest = (open: 5.4, narrow: 3.6)
    private static let windowLargest = 1.7

    /// 実演に使える範囲(窓の座標)．題・押したキー・下のボタンを除く
    public static func room(_ layout: StageLayout) -> StageRect {
        switch layout {
        case .open: StageRect(46, 132, 808, 358)
        case .left: StageRect(494, 84, 388, 456)
        case .right: StageRect(30, 84, 388, 456)
        }
    }

    /// 文に寄る
    private static func line(_ bounds: StageRect, _ layout: StageLayout) -> StageCamera {
        let room = room(layout), largest = layout == .open ? lineLargest.open : lineLargest.narrow
        let scale = min((room.width - 12) / max(bounds.width, 1), largest)
        return StageCamera(scale: scale, x: room.x + 6 - bounds.x * scale, y: lineMiddle - bounds.midY * scale)
    }

    /// 文とウィンドウを，範囲の真ん中に収める
    private static func window(_ bounds: StageRect, _ layout: StageLayout) -> StageCamera {
        let room = room(layout)
        let scale = min(room.width / max(bounds.width, 1), room.height / max(bounds.height, 1), windowLargest)
        return StageCamera(scale: scale, x: room.midX - bounds.midX * scale, y: room.midY - bounds.midY * scale)
    }

    /// コマごとのカメラ．続いている同じ種類のコマは，1 つの構図で写す(打つたびに動かない)
    public static func plan(_ shots: [(shot: Shot, length: Double)], layout: StageLayout, drawing: StageCamera) -> [StageCamera] {
        // 同じ種類が続く範囲ごとにまとめる
        var runs: [Range<Int>] = []
        for index in shots.indices {
            if let last = runs.last, shots[last.lowerBound].shot.kind == shots[index].shot.kind {
                runs[runs.count - 1] = last.lowerBound..<(index + 1)
            } else {
                runs.append(index..<(index + 1))
            }
        }
        var cameras: [StageCamera?] = runs.map { run in
            let bounds = shots[run].compactMap(\.shot.bounds)
            let whole = bounds.dropFirst().reduce(bounds.first) { $0?.union($1) }
            switch shots[run.lowerBound].shot {
            case .drawing: return drawing
            case .line: return whole.map { line($0, layout) }
            case .window: return whole.map { window($0, layout) }
            }
        }
        for index in runs.indices.dropFirst().dropLast() where shots[runs[index].lowerBound].shot.kind == 0 {
            let isBetween = shots[runs[index - 1].lowerBound].shot.kind == 1 && shots[runs[index + 1].lowerBound].shot.kind == 1
            if isBetween, shots[runs[index]].map(\.length).reduce(0, +) < pause { cameras[index] = cameras[index - 1] }
        }
        // 何も写っていない所は，次(無ければ前)の構図にする
        for index in cameras.indices.reversed() where cameras[index] == nil && index + 1 < cameras.count { cameras[index] = cameras[index + 1] }
        var last = drawing, planned: [StageCamera] = []
        for (run, camera) in zip(runs, cameras) {
            last = camera ?? last
            planned += Array(repeating: last, count: run.count)
        }
        return planned
    }
}

extension StageRect {
    public func union(_ other: StageRect) -> StageRect {
        let left = min(x, other.x), top = min(y, other.y)
        return StageRect(left, top, max(maxX, other.maxX) - left, max(maxY, other.maxY) - top)
    }

    init(around middle: StagePoint, _ width: Double, _ height: Double) {
        self.init(middle.x - width / 2, middle.y - height / 2, width, height)
    }

    var middle: StagePoint { StagePoint(midX, midY) }
}
