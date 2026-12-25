/// 相互シフトの配列(薙刀式)の判定．2 つのキーを押している時間が重なれば，押した順にも，押すまでの時間にもよらず 1 つの組にする．
/// 判定時間は使わない．ゆっくり打っても組になり，重ならずに打てばそれぞれの単打になる
/// (配列の作者の説明「お互いをシフトキーだと思って，オンの時の重なりがあれば同時とみなす」．https://oookaworks.seesaa.net/article/522350011.html)．
///
/// - 押したキーは，組になりうるあいだは決めずに待つ．どれかを離すか，組になりえないキーを押したときに，待っているキーを決める．
///   これ以上長い組になりえなければ，押したときに決める
/// - 連続シフト(スペースなど): 押しているあいだ，文字のキーに効く．文字のキーを打たずに離せば，シフトのキーの単打を出す．
///   文字のキーを先に押したときは効かない(文字を押したまま変換のスペースを打っても，シフトの文字にしない)
/// - 続くシフト(ChordRule.Kind.mutualShift): 組にして使ったシフトのキー(濁音のキーなど)を押し続けていれば，次の文字のキーにも効く
/// - 押し続けて OS がくり返すキーは，Backspace や矢印を出すキーだけをくり返す
struct MutualChordJudge: Sendable {
    typealias Stroke = ChordJudge.Stroke

    private struct Press: Sendable {
        var name: String
        var event: KeyEvent
        var time: UInt32
        /// 組にして使ったか．連続シフトのキーは，文字のキーに効いたか
        var used = false
    }

    /// 押しているキー(押した順)
    private var down: [Press] = []
    /// 押しているキーのうち，まだ決めていないもの(押した順)
    private var pending: [Press] = []
    /// 押し続けてくり返しているキーと，その出力
    private var repeating: (name: String, output: String)?

    /// 決まっていない打鍵も，押しているキーも無いか
    var isIdle: Bool { down.isEmpty && pending.isEmpty }

    mutating func press(_ event: KeyEvent, at time: UInt32, layout: ChordLayout) -> [Stroke] {
        guard let name = layout.name(of: event) else { return settle(layout: layout) + [.plain(event)] }
        if event.isRepeat { return repeated(name, event: event, layout: layout) }
        repeating = nil
        // 離したことが届かなかったキーを，押し続けているとみなさない
        down.removeAll { $0.name == name || Self.interval(from: $0.time, to: time) > DefaultSettings.maximumChordHold }
        let held = Set(down.map(\.name))
        pending.removeAll { !held.contains($0.name) }
        let press = Press(name: name, event: event, time: time)
        if layout.holdShifts.contains(name) {
            let strokes = settle(layout: layout)
            down.append(press)
            return strokes
        }
        var strokes: [Stroke] = []
        if !pending.isEmpty, !canExtend(pending.map(\.name) + [name], layout: layout, strictly: false) { strokes += settle(layout: layout) }
        down.append(press)
        pending.append(press)
        if !canExtend(pending.map(\.name), layout: layout, strictly: true) { strokes += settle(layout: layout) }
        return strokes
    }

    mutating func release(_ event: KeyEvent, layout: ChordLayout) -> [Stroke] {
        guard let name = layout.name(of: event) else { return [] }
        repeating = nil
        let isShift = layout.holdShifts.contains(name)
        // シフトのキーを文字のキーより先に離しても，待っている文字のキーには効かせる
        var strokes = isShift || pending.contains { $0.name == name } ? settle(layout: layout) : []
        if let index = down.firstIndex(where: { $0.name == name }) {
            let press = down.remove(at: index)
            if isShift, !press.used { strokes += single(press, layout: layout) }
        }
        return strokes
    }

    /// 待っているキーを，今の組で決める
    mutating func settle(layout: ChordLayout) -> [Stroke] {
        var strokes: [Stroke] = []
        var rest = pending
        pending = []
        while !rest.isEmpty {
            let found = stride(from: rest.count, through: 1, by: -1).lazy.compactMap { count in
                self.output(for: rest.prefix(count).map(\.name), layout: layout).map { (count: count, output: $0.output, shifts: $0.shifts) }
            }.first
            guard let found else {
                strokes += single(rest.removeFirst(), layout: layout)
                continue
            }
            let group = Array(rest.prefix(found.count))
            rest.removeFirst(found.count)
            // 組にしたキーだけを，続くシフトにする．単打で文字を出したキーは，押し続けていてもシフトにしない
            let names = Set(group.map(\.name)).union(found.shifts)
            if names.count > 1 { for index in down.indices where names.contains(down[index].name) { down[index].used = true } }
            strokes.append(.decided(found.output, (group.last ?? group[0]).event))
        }
        return strokes
    }

    // MARK: 行を引く

    /// 押している連続シフトのキー
    private func activeShifts(layout: ChordLayout) -> Set<String> {
        Set(down.map(\.name).filter { layout.holdShifts.contains($0) })
    }

    /// 組にして使ったあとも押し続けている，続くシフトの組．names のキーを含むものは除く
    private func continuing(besides names: Set<String>, layout: ChordLayout) -> [Set<String>] {
        guard !layout.continuingShifts.isEmpty else { return [] }
        let held = Set(down.filter { $0.used && !layout.holdShifts.contains($0.name) }.map(\.name))
        return layout.continuingShifts.filter { $0.isSubset(of: held) && $0.isDisjoint(with: names) }
    }

    /// names のキーの出力と，それに効いたシフトのキー．連続シフトを押していれば，その行だけを引く(行の無い文字のキーは単打)．
    /// 押していなければ，続くシフト，組だけの順に引く
    private func output(for names: [String], layout: ChordLayout) -> (output: String, shifts: Set<String>)? {
        let names = Set(names)
        let shifts = activeShifts(layout: layout)
        if !shifts.isEmpty {
            for shift in shifts { if let output = layout.heldChords[names.union([shift])] { return (output, [shift]) } }
            return names.count == 1 ? layout.chords[names].map { ($0, shifts) } : nil
        }
        for shift in continuing(besides: names, layout: layout) {
            let keys = names.union(shift)
            if let output = layout.chords[keys], layout.continues(keys, with: shift) { return (output, shift) }
        }
        return layout.chords[names].map { ($0, []) }
    }

    /// names に，押しているシフトのキーを合わせた組が，行の一部になっているか．strictly なら，もっと長い行の一部か
    private func canExtend(_ names: [String], layout: ChordLayout, strictly: Bool) -> Bool {
        let names = Set(names)
        let shifts = activeShifts(layout: layout)
        guard shifts.isEmpty else { return shifts.contains { layout.isHeldPartial(names.union([$0]), strictly: strictly) } }
        let partials = strictly ? layout.strictPartials : layout.partials
        if partials.contains(names) { return true }
        return continuing(besides: names, layout: layout).contains { partials.contains(names.union($0)) }
    }

    /// 1 つのキーの単打．行が無ければ，親指キーは普通のキーとして返し，文字のキーは何も出さない
    private func single(_ press: Press, layout: ChordLayout) -> [Stroke] {
        if let output = layout.chords[[press.name]] { return [.decided(output, press.event)] }
        return ChordLayout.specialKeyNames[press.name] == nil ? [] : [.plain(press.event)]
    }

    /// 押し続けて OS がくり返したキー．操作を出すキー(Backspace など)を 1 つだけ押し続けているときに，その操作をくり返す
    private mutating func repeated(_ name: String, event: KeyEvent, layout: ChordLayout) -> [Stroke] {
        if let repeating, repeating.name == name { return [.decided(repeating.output, event)] }
        guard pending.count == 1, pending[0].name == name, let output = output(for: [name], layout: layout)?.output,
              ChordOutput(output)?.startsWithKey == true else { return [] }
        repeating = (name, output)
        return settle(layout: layout) + [.decided(output, event)]
    }

    /// 2 つの時刻の間(ミリ秒)．時刻は 32 ビットで一周するので，差を符号付きで読む
    private static func interval(from first: UInt32, to second: UInt32) -> Int {
        max(Int(Int32(bitPattern: second &- first)), 0)
    }
}
