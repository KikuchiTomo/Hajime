/// 同時打鍵の配列(ChordLayout)の判定．打ったキーと時刻を順に受け取り，決まった打鍵(出す文字列か，配列にないキー)を返す．
/// 親指シフトの判定(ThumbShiftJudge)を，文字のキーどうしの同時押し(2〜3 キー)と，前置シフト・連続シフトに広げたもの．
///
/// - 同時打鍵: 行のキーを，最初のキーを押してから判定時間(window)以内に押し切ったら，順を問わず 1 つの行にする．
///   もっと長い行の一部になりうるキーは，ほかのキーを押すか，離すか，判定時間が過ぎるまで待つ．
///   組にならなかったキーは，先に押したものから，当たる行のうちいちばんキーの多いもので決める
/// - 離す順: 待っているキーを離したら，待たずに今の組で決める．組になるキーを押す前に離せば単打になる
/// - 前置シフト: シフトのキーを押す(離してもよい)と次の 1 回の文字のキーに効く．文字のキーが行になければ，シフトのキーの単打を出す
/// - 連続シフト: シフトのキーを押しているあいだ，文字のキーに効く．ほかのキーを打たずに離せば，シフトのキーの単打を出す
/// - 同時打鍵の連続シフト(ChordRule.Kind.sustained): 連続シフトに加えて，文字のキーを先に押して判定時間のうちにシフトのキーを押しても，
///   同じ文字になる．文字のキーを先に押したときは，シフトのキーが来るか判定時間が過ぎるまで待つ
///
/// 相互シフトの行のある配列(ChordLayout.isMutual)は，時間でなくキーの重なりで判定するので，MutualChordJudge に任せる．
///
/// 時刻は OS がキーを受けた時刻(KeyEvent.pressedAt)で比べる．離したことを知らせない OS では release を呼ばなくてよい
public struct ChordJudge: Sendable {
    /// 決まった打鍵．決まった順に並ぶ
    public enum Stroke: Sendable, Equatable {
        /// 配列の行で決まった文字列．event は，組のキーのうち文字のキー(無ければ組の最初のキー)
        case text(String, KeyEvent)
        /// 配列に行のないキー(親指キーの単打など)．普通のキーとして処理する
        case plain(KeyEvent)

        /// 行の出力が「{key}」だけなら，配列に行が無いキーと同じに扱う
        static func decided(_ output: String, _ event: KeyEvent) -> Stroke {
            output == ChordOutput.ownKey ? .plain(event) : .text(output, event)
        }

        /// 単打の行が無いキー．親指キーは普通のキーとして返し，文字のキーは何も出さない
        static func unlisted(_ name: String, _ event: KeyEvent) -> [Stroke] {
            ChordLayout.specialKeyNames[name] == nil ? [] : [.plain(event)]
        }
    }

    private struct Press: Sendable {
        var name: String
        var event: KeyEvent
        var time: UInt32
    }

    private struct Held: Sendable {
        var press: Press
        var used = false
    }

    private var pending: [Press] = []
    private var held: [Held] = []
    private var armed: Press?
    /// 最後に決まった文字列．押し続けて OS がくり返すキーを，同じ文字列にする
    private var last: (name: String, text: String)?
    private var mutual = MutualChordJudge()

    public init() {}

    /// 決まっていない打鍵や，押している・待っているシフトのキーが無いか
    public var isIdle: Bool { pending.isEmpty && held.isEmpty && armed == nil && mutual.isIdle }

    /// 判定時間の経過を待つ打鍵があるか
    public var isWaiting: Bool { !pending.isEmpty }

    /// 最後のキーを押してから，決まっていない打鍵を決めるまでの時間(ミリ秒)．待つ打鍵が無ければ nil
    public func wait(window: Int) -> Int? {
        pending.isEmpty ? nil : window
    }

    /// キーを押した．配列に使えないキー(keyName が nil)は，待っている打鍵を決めて，普通のキーとして返す
    public mutating func press(_ event: KeyEvent, at time: UInt32, window: Int, layout: ChordLayout) -> [Stroke] {
        if layout.isMutual { return mutual.press(event, at: time, layout: layout) }
        guard let name = Self.name(of: event, in: layout) else { return flush(layout: layout) + [.plain(event)] }
        let press = Press(name: name, event: event, time: time)
        if event.isRepeat { return repeated(press, layout: layout) }
        var strokes: [Stroke] = []
        if let first = pending.first, KeyEvent.interval(from: first.time, to: time) > window { strokes += settle(layout: layout) }
        if layout.holdShifts.contains(name) { return strokes + hold(press, layout: layout) }
        if let shift = armed {
            armed = nil
            // シフトのキーを続けて打つ組(d のあとの k，d のあとの d)もある
            if let text = layout.prefixes[.init(shift: shift.name, key: name)] {
                return strokes + [decided(text, [shift, press])]
            }
            strokes += single(shift, layout: layout)
        }
        if layout.prefixShifts.contains(name) {
            strokes += settle(layout: layout)
            armed = press
            return strokes
        }
        if let index = held.lastIndex(where: { layout.holds[.init(shift: $0.press.name, key: name)] != nil }),
           let text = layout.holds[.init(shift: held[index].press.name, key: name)] {
            strokes += settle(layout: layout)
            held[index].used = true
            return strokes + [decided(text, [held[index].press, press])]
        }
        // 行の無い文字のキーを打っても，押しているシフトのキーは「ほかのキーを打った」ことになり，離したときに単打を出さない
        for index in held.indices { held[index].used = true }
        return strokes + gather(press, layout: layout)
    }

    /// 連続シフトのキーを押した
    private mutating func hold(_ press: Press, layout: ChordLayout) -> [Stroke] {
        let shift = press.name
        var strokes: [Stroke] = []
        // 同時打鍵の連続シフト: 文字のキーを先に押して待っているところへシフトのキーが来たら，その文字のキーと組にする
        let index = layout.sustainShifts.contains(shift) ? pending.lastIndex { layout.holds[.init(shift: shift, key: $0.name)] != nil } : nil
        if let index, let text = layout.holds[.init(shift: shift, key: pending[index].name)] {
            let key = pending[index]
            let newer = Array(pending[(index + 1)...])
            pending = Array(pending[..<index])
            strokes += settle(layout: layout)
            strokes.append(decided(text, [key, press]))
            pending = newer
        }
        strokes += settle(layout: layout)
        held.removeAll { $0.press.name == shift }
        held.append(Held(press: press, used: index != nil))
        return strokes
    }

    /// シフトの効いていないキーを，待っている打鍵と組にする．もっと長い組になりうるあいだは待ち，組になりえなければ，待っている打鍵を先に決める
    private mutating func gather(_ press: Press, layout: ChordLayout) -> [Stroke] {
        let name = press.name
        var strokes: [Stroke] = []
        let names = Set((pending + [press]).map(\.name))
        if names.count == pending.count + 1, layout.partials.contains(names) {
            pending.append(press)
            // もっと長い行の一部でない組が行そのものになったら，待たずに決める．
            // 同時打鍵の連続シフトの行がある文字のキーは，単打の行があっても，シフトのキーが来るか判定時間が過ぎるまで待つ
            let awaitsShift = names.count == 1 && layout.sustainKeys.contains(name)
            if layout.chords[names] != nil, !layout.strictPartials.contains(names), !awaitsShift { strokes += settle(layout: layout) }
            return strokes
        }
        strokes += settle(layout: layout)
        if layout.strictPartials.contains([name]) || layout.sustainKeys.contains(name) {
            pending = [press]
        } else {
            strokes += single(press, layout: layout)
        }
        return strokes
    }

    /// キーを離した
    public mutating func release(_ event: KeyEvent, at time: UInt32, layout: ChordLayout) -> [Stroke] {
        if layout.isMutual { return mutual.release(event, layout: layout) }
        guard let name = Self.name(of: event, in: layout) else { return [] }
        if let index = held.firstIndex(where: { $0.press.name == name }) {
            let shift = held.remove(at: index)
            return shift.used ? [] : single(shift.press, layout: layout)
        }
        if pending.contains(where: { $0.name == name }) { return settle(layout: layout) }
        return []
    }

    /// 判定時間が過ぎた．待っている同時打鍵を，今の組で決める(前置シフトと連続シフトは変えない)
    public mutating func settle(layout: ChordLayout) -> [Stroke] {
        var strokes: [Stroke] = []
        var rest = pending
        pending = []
        while !rest.isEmpty {
            var count = rest.count
            while count > 0 {
                let group = Array(rest.prefix(count))
                if let text = layout.chords[Set(group.map(\.name))] {
                    strokes.append(decided(text, group))
                    break
                }
                count -= 1
            }
            if count == 0 {
                strokes += single(rest[0], layout: layout)
                rest.removeFirst()
            } else {
                rest.removeFirst(count)
            }
        }
        return strokes
    }

    /// 決まっていない打鍵をすべて決める．待っている前置シフトも，文字のキーが来なかったものとして決める．
    /// ほかのキーを打ったとき，入力欄を離れるときに呼ぶ(押している連続シフトは，離すまで残す)
    public mutating func flush(layout: ChordLayout) -> [Stroke] {
        if layout.isMutual { return mutual.settle(layout: layout) }
        return settle(layout: layout) + disarm(layout: layout)
    }

    private mutating func disarm(layout: ChordLayout) -> [Stroke] {
        guard let shift = armed else { return [] }
        armed = nil
        return single(shift, layout: layout)
    }

    /// 押し続けて OS がくり返したキー．組にして出した文字列と同じキーなら，同じ文字列をくり返す
    private mutating func repeated(_ press: Press, layout: ChordLayout) -> [Stroke] {
        if layout.holdShifts.contains(press.name) || layout.prefixShifts.contains(press.name) { return [] }
        let strokes = flush(layout: layout)
        if let last, last.name == press.name { return strokes + [.decided(last.text, press.event)] }
        return strokes + single(press, layout: layout)
    }

    /// 1 つのキーの単打
    private mutating func single(_ press: Press, layout: ChordLayout) -> [Stroke] {
        guard let text = layout.chords[[press.name]] else { return Stroke.unlisted(press.name, press.event) }
        return [decided(text, [press])]
    }

    private mutating func decided(_ text: String, _ presses: [Press]) -> Stroke {
        func isCharacter(_ press: Press) -> Bool {
            if case .character = press.event.key { true } else { false }
        }
        let primary = presses.first(where: isCharacter) ?? presses[0]
        // 押し続けるときの目印は，最後に押した文字のキー(無ければ最後のキー)
        last = ((presses.last(where: isCharacter) ?? presses[presses.count - 1]).name, text)
        return .decided(text, primary.event)
    }

    /// 配列の行に無いキーも，待っている打鍵を決めるために名前で扱う
    private static func name(of event: KeyEvent, in layout: ChordLayout) -> String? { layout.name(of: event) ?? ChordLayout.keyName(for: event) }
}

extension ChordJudge: CustomStringConvertible, CustomDebugStringConvertible {
    // 打ったキーは入力内容なので，ログには決まっていない打鍵があるかだけを出す
    public var description: String { "ChordJudge(isIdle: \(isIdle))" }
    public var debugDescription: String { description }
}
