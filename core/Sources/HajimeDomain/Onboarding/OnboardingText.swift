import Foundation

extension OnboardingGuide {
    /// ボタンや見出しの文．名前は JSON の ui と同じ(抜けていないことはテストで確かめる)
    public func text(_ name: String) -> String { ui[name] ?? name }

    /// 場面に出すターミナルの名前(入力欄を黒い背景にするページの，最初のアプリの名前)
    public var terminalName: String? {
        pages.first { $0.look == .term }?.scenes.lazy.flatMap(\.steps).compactMap { $0["app"].map(OnboardingPlayer.keyText) }.first
    }

    public func pageIndex(_ id: String) -> Int? { pages.firstIndex { $0.id == id } }

    /// index のページの章の番号
    public func chapterIndex(ofPage index: Int) -> Int {
        guard pages.indices.contains(index) else { return 0 }
        return chapters.firstIndex { $0.id == pages[index].chapter } ?? 0
    }

    /// 組み合わせのキー(Ctrl+Opt+E)を，macOS の書き方(⌃⌥E)にする
    public func macKeys(_ combination: String) -> String {
        combination.split(separator: "+").map { macKeyLabel(String($0), single: false) }.joined()
    }

    /// 文の中のキーの書き方({Ctrl+Opt+E})を，画面に出す名前(⌃⌥E)にする．
    /// 単語の書式({date})のような，+ の無い {} はそのまま残す
    public func macText(_ text: String) -> String {
        var result = ""
        var rest = Substring(text)
        while let start = rest.firstIndex(of: "{"), let end = rest[start...].firstIndex(of: "}") {
            let inside = rest[rest.index(after: start)..<end]
            // 修飾キーで始まるものだけがキー({date+3b} は書式)
            let isKey = ["Ctrl", "Shift", "Opt"].contains(String(inside.prefix { $0 != "+" }))
            result += rest[..<start]
            result += isKey ? macKeys(String(inside)) : String(rest[start...end])
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }

    /// page の，macOS の補足の文
    public func macNotes(_ page: Page) -> [String] {
        ["all", "mac"].compactMap { page.os?[$0] }.map(macText)
    }

    /// 「設定の「外観」で編集」．place は places の名前
    public func editText(_ place: String) -> String {
        text("editIn").replacingOccurrences(of: "%@", with: places[place] ?? place)
    }
}

extension OnboardingGuide.Setting {
    /// 範囲に収め，刻みにそろえた値
    public func snapped(_ value: Double) -> Double {
        guard let min, let max else { return value }
        let step = self.step ?? 1
        let snapped = min + ((Swift.min(Swift.max(value, min), max) - min) / step).rounded() * step
        // 0.1 を足し続けたときの端数を落とす
        return (Swift.min(Swift.max(snapped, min), max) * 1000).rounded() / 1000
    }

    /// 数の値に添えて出す文(「0.4 秒」「オフ」「100 %」)
    public func numberText(_ value: Double) -> String {
        if value == 0, let zero { return zero }
        let shown = percent == true ? value * 100 : value
        let hasFraction = percent != true && step.map { $0 != $0.rounded() } == true
        let number = hasFraction ? String(format: "%.1f", shown) : String(Int(shown.rounded()))
        return unit.map { "\(number) \($0)" } ?? number
    }
}
