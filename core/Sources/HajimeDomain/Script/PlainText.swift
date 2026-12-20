/// 「どの文字も 1 字で 1 つの Character になり，ほかの文字と正規化で同じにならない」文字だけでできた文字列．
/// この文字列どうしなら，String の比べ方(正規化で同じなら等しい)と文字(Unicode スカラー)の並びの比べ方が一致する．
/// 語の書き方の規則(ReadingNotation・UsageWriting)が，どの規則にも当たらない語をすばやく見分けるために使う．
/// 普通でない文字(結合文字，異体字選択子，互換用の漢字など)を含むときは isPlain が false になり，呼ぶ側は今までの比べ方に任せる
struct PlainText: Sendable {
    let scalars: [Unicode.Scalar]
    let isPlain: Bool

    init(_ text: String) {
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(text.utf8.count)
        var plain = true
        for scalar in text.unicodeScalars {
            if !Self.isPlain(scalar) { plain = false; break }
            scalars.append(scalar)
        }
        self.scalars = plain ? scalars : []
        isPlain = plain
    }

    /// 1 字で 1 つの Character になり，正規化でほかの 1 字と同じにならない文字．
    /// ASCII の印字文字，ひらがな(濁点などの結合文字は含まない)，カタカナ，長音，々，漢字(互換用の漢字は含まない)
    static func isPlain(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x20...0x7E, 0x3005, 0x3041...0x3096, 0x30A1...0x30FA, 0x30FC, 0x4E00...0x9FFF: true
        default: false
        }
    }

    /// part の文字の並びを含むか．どちらも isPlain のときだけ呼ぶ
    func contains(_ part: PlainText) -> Bool {
        let count = scalars.count, size = part.scalars.count
        guard size > 0 else { return true }
        guard count >= size else { return false }
        let first = part.scalars[0]
        var start = 0
        while start + size <= count {
            if scalars[start] == first {
                var matched = true
                var offset = 1
                while offset < size {
                    if scalars[start + offset] != part.scalars[offset] { matched = false; break }
                    offset += 1
                }
                if matched { return true }
            }
            start += 1
        }
        return false
    }

    /// 先頭が part の文字の並びか(start 字目から)．どちらも isPlain のときだけ呼ぶ
    func hasPrefix(_ part: PlainText, from start: Int = 0) -> Bool {
        guard scalars.count - start >= part.scalars.count else { return false }
        for offset in 0..<part.scalars.count where scalars[start + offset] != part.scalars[offset] { return false }
        return true
    }
}
