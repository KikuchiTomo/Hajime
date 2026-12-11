import AppKit

/// 文字を決まった幅に収める．候補ウィンドウの幅には上限があるので(size.candidate.max-width)，長い文の候補は末尾を「…」で省く
enum TextFitting {
    /// 文字の行の箱(書体の ascender から descender まで)の縦の真ん中を midY に合わせて描く．
    /// 日本語の字を代わりの書体で描くと NSString の行の高さが変わり，行の高さで真ん中に置くと字が上下にずれるので，書体の値でベースラインを決める．
    /// ベースラインと x は整数に丸め，文字の輪郭をぼかさない．上下が反転した(isFlipped の)ビューでもそうでないビューでも使える
    static func draw(_ text: String, attributes: [NSAttributedString.Key: Any], x: CGFloat, midY: CGFloat) {
        draw(NSAttributedString(string: text, attributes: attributes), x: x, midY: midY)
    }

    /// 書体の違う文字を並べた 1 行(候補の文字と絵文字の名前など)．ベースラインは先頭の文字の書体で決める
    static func draw(_ line: NSAttributedString, x: CGFloat, midY: CGFloat) {
        guard line.length > 0, let font = line.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return }
        let flipped = NSGraphicsContext.current?.isFlipped ?? true
        let offset = (font.ascender + font.descender) / 2
        let baseline = (flipped ? midY + offset : midY - offset).rounded()
        line.draw(with: NSRect(x: x.rounded(), y: baseline, width: CGFloat.greatestFiniteMagnitude, height: 0), options: [], context: nil)
    }

    /// 幅に収まるよう末尾を「…」で省く．省く位置は二分探索で決め，測る回数を文字数の対数に抑える(長い文でも打鍵を遅らせない)
    static func truncated(_ text: String, attributes: [NSAttributedString.Key: Any], width: CGFloat) -> String {
        guard text.size(withAttributes: attributes).width > width else { return text }
        let characters = Array(text)
        var low = 0, high = characters.count
        while low < high {
            let middle = (low + high + 1) / 2
            if (String(characters[..<middle]) + "…").size(withAttributes: attributes).width <= width {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low == 0 ? "" : String(characters[..<low]) + "…"
    }

    /// 幅に収まるよう省く．keeping より後ろの字(ほかの候補と違うところ)をなるべく見せるため，先に頭を「…」で省き，
    /// それでも入らなければ末尾も省く．keeping が 0 なら末尾だけを省く
    static func truncated(_ text: String, attributes: [NSAttributedString.Key: Any], width: CGFloat, keeping index: Int) -> String {
        guard text.size(withAttributes: attributes).width > width else { return text }
        let characters = Array(text)
        let keep = min(index, characters.count)
        guard keep > 0 else { return truncated(text, attributes: attributes, width: width) }
        func fits(_ start: Int) -> Bool { ("…" + String(characters[start...])).size(withAttributes: attributes).width <= width }
        guard fits(keep) else { return truncated("…" + String(characters[keep...]), attributes: attributes, width: width) }
        // 頭を省く字数をなるべく少なくする(start が大きいほど短い)
        var low = 1, high = keep
        while low < high {
            let middle = (low + high) / 2
            if fits(middle) { high = middle } else { low = middle + 1 }
        }
        return "…" + String(characters[low...])
    }

    /// 幅に収まるよう頭を「…」で省く(終わりの側を見せる)．入力中の読みのウィンドウで，打ったばかりの字を見せるのに使う．
    /// 「…」と終わりの 1 字も入らなければ空にする
    static func truncatedHead(_ text: String, attributes: [NSAttributedString.Key: Any], width: CGFloat) -> String {
        guard text.size(withAttributes: attributes).width > width else { return text }
        let characters = Array(text)
        func fits(_ start: Int) -> Bool { ("…" + String(characters[start...])).size(withAttributes: attributes).width <= width }
        // 省く字数をなるべく少なくする(start が大きいほど短い)
        var low = 1, high = characters.count
        while low < high {
            let middle = (low + high) / 2
            if fits(middle) { high = middle } else { low = middle + 1 }
        }
        return low >= characters.count ? "" : "…" + String(characters[low...])
    }

    /// ほかの候補と頭から同じ字数(いちばん長く一致する候補との)．一覧で，候補ごとに違うところを見せるのに使う
    static func sharedPrefixLength(of text: String, among others: [String]) -> Int {
        let characters = Array(text)
        var longest = 0
        for other in others where other != text {
            var count = 0
            for (a, b) in zip(characters, other) {
                guard a == b else { break }
                count += 1
            }
            longest = max(longest, count)
        }
        return longest
    }
}
