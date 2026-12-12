/// 親指シフト入力の同時打鍵の判定．打ったキーと時刻を順に受け取り，文字のキーが単独か，どの親指キーと同時かを決める．
///
/// 決まりは「NICOLA配列規格書」の「5. 同時打鍵」に従う(コメントの番号は規格書の節)．
/// - 文字のキーと親指キーを判定時間(window)以内のずれで押したら，どちらが先でも同時とみなす(5.2)
/// - 文字・親指・文字(親指・文字・親指)と続けて押したら，押した時刻の近いほうを組にする(5.4.2)
/// - 判定時間のあいだに組になるキーが来なければ単独と決める．ほかの文字のキーが来たときと，キーを離したときは，待たずに決める(5.3)
/// - 文字のキーを離すのが親指キーを押した直後なら，続けて打ったキーがたまたま重なったとみなす(5.5.2)
/// - 親指キー 1 回で 1 文字にだけ効く．押し続けても，次の文字には効かない
///
/// 時刻は OS がキーを受けた時刻(KeyEvent.pressedAt)で比べる．前のキーの処理に時間がかかって次のキーが遅れて届いても，判定は変わらない．
/// 離したことを知らせない OS では release を呼ばなくてよい．そのときは判定時間だけで決まる
public struct ThumbShiftJudge: Sendable, Equatable {
    public typealias Thumb = ThumbShiftLayout.Thumb

    /// 決まった打鍵．決まった順に並ぶ
    public enum Stroke: Sendable, Equatable {
        /// 文字のキー．thumb は同時に打った親指キー(単独なら nil)
        case character(KeyEvent, thumb: Thumb?)
        /// 親指キーの単独の打鍵
        case thumb(KeyEvent)
    }

    private struct Press: Sendable, Equatable {
        var event: KeyEvent
        var time: UInt32
    }

    private enum State: Sendable, Equatable {
        case idle
        /// 文字のキーを押し，親指キーが続くかを待っている
        case character(Press)
        /// 親指キーを押し，文字のキーが続くかを待っている
        case thumb(Press, Thumb)
        /// 文字・親指の順に押した．親指キーにもっと近い文字のキーが続くかを待っている
        case characterThenThumb(Press, Press, Thumb)
        /// 親指・文字の順に押した．文字のキーにもっと近い親指キーが続くかを待っている
        case thumbThenCharacter(Press, Thumb, Press)
    }

    private var state = State.idle
    /// 最後に決まった文字の打鍵．押し続けて OS がくり返すキーを，同じ文字にする
    private var last: (label: String?, thumb: Thumb?)?
    /// 文字と組にした親指キー．押し続けて OS がくり返しても，単独の打鍵にしない
    private var consumedThumb: Thumb?

    public init() {}

    public static func == (left: ThumbShiftJudge, right: ThumbShiftJudge) -> Bool {
        left.state == right.state && left.last?.label == right.last?.label && left.last?.thumb == right.last?.thumb
            && left.consumedThumb == right.consumedThumb
    }

    /// 決まっていない打鍵が無いか
    public var isIdle: Bool { state == .idle }

    /// 最後のキーを押してから，決まっていない打鍵を決めるまでの時間(ミリ秒)．決まっていない打鍵が無ければ nil
    public func wait(window: Int) -> Int? {
        switch state {
        case .idle: nil
        case .character, .thumb: window
        // 前のずれより近いキーだけが組を変えられるので，前のずれの時間だけ待てばよい
        case .characterThenThumb(let character, let thumb, _): min(window, Self.interval(from: character, to: thumb))
        case .thumbThenCharacter(let thumb, _, let character): min(window, Self.interval(from: thumb, to: character))
        }
    }

    /// 文字のキーを押した
    public mutating func press(character event: KeyEvent, at time: UInt32, window: Int) -> [Stroke] {
        if event.isRepeat {
            // 押し続けたキー．組にした親指キーも押し続けているとみなし，同じ文字をくり返す(規格書の「7. キーリピートについて」)
            let settled = flush()
            let thumb = last?.label == event.keyLabel ? last?.thumb : nil
            return settled + [decided(event, thumb: thumb)]
        }
        let press = Press(event: event, time: time)
        switch state {
        case .thumb(let thumbPress, let thumb) where Self.interval(from: thumbPress, to: press) <= window:
            state = .thumbThenCharacter(thumbPress, thumb, press)
            return []
        case .characterThenThumb(let character, let thumbPress, let thumb)
            where Self.isCloser(press, to: thumbPress, than: character, window: window):
            // 親指キーは後の文字のもの(5.4.2 の t1 ＞ t2)
            state = .thumbThenCharacter(thumbPress, thumb, press)
            return [decided(character.event, thumb: nil)]
        default:
            let settled = flush()
            state = .character(press)
            return settled
        }
    }

    /// 親指キーを押した
    public mutating func press(thumb: Thumb, event: KeyEvent, at time: UInt32, window: Int) -> [Stroke] {
        if event.isRepeat {
            let settled = flush()
            // 文字と組にした親指キーを押し続けているだけなら，単独の打鍵にしない
            return consumedThumb == thumb ? settled : settled + [.thumb(event)]
        }
        let press = Press(event: event, time: time)
        switch state {
        case .character(let character) where Self.interval(from: character, to: press) <= window:
            state = .characterThenThumb(character, press, thumb)
            return []
        case .thumbThenCharacter(let first, _, let character) where Self.isCloser(press, to: character, than: first, window: window):
            // 文字は後の親指キーのもの．前の親指キーは単独になる
            state = .characterThenThumb(character, press, thumb)
            return [.thumb(first.event)]
        default:
            let settled = flush()
            consumedThumb = nil
            state = .thumb(press, thumb)
            return settled
        }
    }

    /// 文字のキーを離した(label はキーの刻印)
    public mutating func release(character label: String, at time: UInt32) -> [Stroke] {
        switch state {
        case .character(let character) where character.event.keyLabel == label:
            return flush()
        case .thumbThenCharacter(_, _, let character) where character.event.keyLabel == label:
            return flush()
        case .characterThenThumb(let character, let thumbPress, let thumb) where character.event.keyLabel == label:
            let overlap = Self.interval(from: thumbPress, to: Press(event: character.event, time: time))
            guard Double(Self.interval(from: character, to: thumbPress)) > Double(overlap) * DefaultSettings.thumbShiftOverlapRatio else { return flush() }
            // 親指キーを押した直後に離したので，続けて打ったもの．親指キーは次の文字と組になるかを待つ
            state = .thumb(thumbPress, thumb)
            return [decided(character.event, thumb: nil)]
        default:
            return []
        }
    }

    /// 親指キーを離した
    public mutating func release(thumb: Thumb) -> [Stroke] {
        switch state {
        case .thumb(_, thumb), .characterThenThumb(_, _, thumb), .thumbThenCharacter(_, thumb, _): flush()
        default: []
        }
    }

    /// 決まっていない打鍵を，今の組で決める．判定時間が過ぎたとき，ほかのキーを打ったとき，入力欄を離れるときに呼ぶ
    public mutating func flush() -> [Stroke] {
        defer { state = .idle }
        switch state {
        case .idle:
            return []
        case .character(let character):
            return [decided(character.event, thumb: nil)]
        case .thumb(let thumbPress, _):
            return [.thumb(thumbPress.event)]
        case .characterThenThumb(let character, _, let thumb), .thumbThenCharacter(_, let thumb, let character):
            return [decided(character.event, thumb: thumb)]
        }
    }

    private mutating func decided(_ event: KeyEvent, thumb: Thumb?) -> Stroke {
        last = (event.keyLabel, thumb)
        if let thumb { consumedThumb = thumb }
        return .character(event, thumb: thumb)
    }

    /// press が target に，前の other より近いか(同じなら前のほうを組にする．5.4.2 の t1 ≦ t2)
    private static func isCloser(_ press: Press, to target: Press, than other: Press, window: Int) -> Bool {
        let gap = interval(from: target, to: press)
        return gap <= window && gap < interval(from: other, to: target)
    }

    /// 2 つのキーを押した時刻の間(ミリ秒)．時刻は 32 ビットで一周するので，差を符号付きで読む．逆順に届いたら 0 とみなす
    private static func interval(from first: Press, to second: Press) -> Int {
        max(Int(Int32(bitPattern: second.time &- first.time)), 0)
    }
}

extension ThumbShiftJudge: CustomStringConvertible, CustomDebugStringConvertible {
    // 打ったキーは入力内容なので，ログには決まっていない打鍵があるかだけを出す
    public var description: String { "ThumbShiftJudge(isIdle: \(isIdle))" }
    public var debugDescription: String { description }
}
