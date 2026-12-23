/// コマを順に見せる進み方．時計は持たず，次のコマまでの時間(delay)が過ぎたら呼ぶ側が step を呼ぶ．
/// 「キー操作」では，利用者がキーを押すまで待つコマの前で止まる．打ったキーは記録しない
public struct OnboardingPlayback: Sendable, Equatable {
    /// 見本の見方
    public enum Mode: Sendable, Equatable {
        case watch
        /// 利用者がキーを押して進める
        case keys
        /// 利用者が自分の Hajime IME で打つ
        case trial
    }

    public let frames: [OnboardingFrame]
    /// 動きを減らすときに見せるコマの番号
    public let stills: [Int]
    public let mode: Mode
    /// 動きを減らす設定で，場面を 1 コマずつ見せているか
    public let isStill: Bool
    /// 初めに戻る前に足す時間(ミリ秒)
    private let loopGap: Double
    /// 今のコマ．「キー操作」で最初のキーを待っているあいだは nil
    public private(set) var index: Int?
    /// 利用者がキーを押すのを待っているか
    public private(set) var isWaiting = false
    /// 入力中の文字・確定・ウィンドウの種類が替わるたびに進む番号．描く側は，番号が変わったら動きを付ける
    public private(set) var textChange = 0
    public private(set) var commitChange = 0
    public private(set) var panelChange = 0

    public init(frames: [OnboardingFrame], mode: Mode, reducesMotion: Bool, loopGap: Double) {
        self.frames = frames
        self.mode = mode
        self.loopGap = loopGap
        stills = OnboardingPlayer.stills(frames)
        isStill = reducesMotion && mode == .watch
        if isStill {
            // ウィンドウの出ている最後の場面を見せておく
            index = stills.last { frames[$0].panel != nil } ?? stills.last
        } else if mode == .keys, frames.first?.waits == true {
            isWaiting = true
        } else if !frames.isEmpty {
            index = 0
        }
    }

    /// 今見せるコマ
    public var frame: OnboardingFrame? {
        if let index { return frames[index] }
        guard let first = frames.first else { return nil }
        // 最初のキーを待つあいだは，まだ何も打っていない画面
        var blank = OnboardingFrame()
        blank.app = first.app
        blank.mode = first.mode
        return blank
    }

    /// 利用者のキーを待っているコマ
    public var awaited: OnboardingFrame? { isWaiting ? frames[next] : nil }

    private var next: Int {
        guard let index, index + 1 < frames.count else { return 0 }
        return index + 1
    }

    /// 次に step を呼ぶまでの時間(ミリ秒)．時間では進まなければ nil
    public var delay: Double? {
        guard mode != .trial, !isStill, !isWaiting, let index else { return nil }
        return frames[index].duration + (index + 1 == frames.count ? loopGap : 0)
    }

    /// 今のコマの時間が過ぎた
    public mutating func step() {
        guard delay != nil else { return }
        if mode == .keys, frames[next].waits { isWaiting = true } else { show(next) }
    }

    /// 待っていたキーが押された(画面のキーを押したときも)
    public mutating func accept() {
        guard isWaiting else { return }
        show(next)
    }

    /// 「キー操作」でキーが押された．次に押すキーと同じなら，あいだのコマを飛ばして進める(前の字を見せ終わる前に打っても取りこぼさない)
    public mutating func press(matching isExpected: (OnboardingFrame) -> Bool) -> Bool {
        guard mode == .keys, !frames.isEmpty else { return false }
        guard let wanted = (next..<frames.count).first(where: { frames[$0].waits }), isExpected(frames[wanted]) else { return false }
        show(wanted)
        return true
    }

    /// 動きを減らすときに，番号で場面を選ぶ
    public mutating func showStill(_ number: Int) {
        guard isStill, stills.indices.contains(number) else { return }
        index = stills[number]
    }

    private mutating func show(_ wanted: Int) {
        let old = frame
        index = wanted
        isWaiting = false
        let new = frames[wanted]
        if old?.marked != new.marked || wanted == 0 { textChange += 1 }
        if new.marked.isEmpty, new.committed.count > (old?.committed.count ?? 0) { commitChange += 1 }
        if old?.panelKind != new.panelKind || wanted == 0 { panelChange += 1 }
    }

    /// 入力モードを見せるコマか(切り替わったコマと，その次)
    public var modeLabel: String? { index.flatMap(modeLabel) }

    /// index のコマで，入力モードを見せるなら，その名前
    public func modeLabel(at index: Int) -> String? {
        guard let mode = frames[index].mode else { return nil }
        var changed = index
        while changed > 0, frames[changed - 1].mode == mode { changed -= 1 }
        return index <= changed + 1 ? mode : nil
    }

    /// 続けて打った字を，古い順に limit 個まで
    public func typedRun(limit: Int) -> [String] {
        guard let index else { return [] }
        return frames[...index].reversed().prefix { $0.typed != nil }.prefix(limit).compactMap(\.typed).reversed()
    }
}
