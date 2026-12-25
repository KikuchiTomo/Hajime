/// OS が持たない英字のキー配列の表．キーの位置(JIS キーボードの刻印．KeyEvent.keyLabel)と Shift から文字を決める．
/// macOS は OS に入っていない配列に切り替えられないので，この表で打つ．Windows と Linux の同じ表は apps/windows/crates/tsf/src/layout.rs
public struct LetterLayout: Sendable {
    private let plain: [String: Character]
    private let shifted: [String: Character]

    /// 段ごとのキー(JIS キーボードの刻印)．US 配列のキーボードでは，記号のキーの刻印が違うだけで，同じ位置のキー
    private static let keys = ["1234567890-^", "qwertyuiop@[", "asdfghjkl;:]", "zxcvbnm,./"]

    private init(plain: [String], shifted: [String], extra: [(key: String, plain: Character, shifted: Character)] = []) {
        func table(_ rows: [String], _ extra: [(String, Character)]) -> [String: Character] {
            Dictionary(uniqueKeysWithValues: zip(Self.keys, rows).flatMap { keys, row in zip(keys, row).map { (String($0), $1) } } + extra)
        }
        self.plain = table(plain, extra.map { ($0.key, $0.plain) })
        self.shifted = table(shifted, extra.map { ($0.key, $0.shifted) })
    }

    /// 打ったキーの文字．表に無いキー(スペース・テンキーなど)は nil．大文字のロックは英字にだけ効く
    public func character(forKey key: String, shift: Bool, capsLock: Bool) -> Character? {
        guard let plain = plain[key] else { return nil }
        return shift != (capsLock && plain.isLetter) ? shifted[key] : plain
    }

    /// 大西配列(作者 大西拓磨)．数字の段の - のキーが / になる
    static let onishi = LetterLayout(plain: ["1234567890/=", "qlu,.fwryp[]", "eiao-ktnsh'\\", "zxcv;gdmjb"],
                                     shifted: ["!@#$%^&*()?+", "QLU<>FWRYP{}", "EIAO_KTNSH\"|", "ZXCV:GDMJB"], extra: [("`", "`", "~")])
    /// Colemak-DH(ANSI)
    static let colemakDH = LetterLayout(plain: ["1234567890-=", "qwfpbjluy;[]", "arstgmneio'\\", "xcdvzkh,./"],
                                        shifted: ["!@#$%^&*()_+", "QWFPBJLUY:{}", "ARSTGMNEIO\"|", "XCDVZKH<>?"], extra: [("`", "`", "~")])
    /// Workman(作者 OJ Bucao)
    static let workman = LetterLayout(plain: ["1234567890-=", "qdrwbjfup;[]", "ashtgyneoi'\\", "zxmcvkl,./"],
                                      shifted: ["!@#$%^&*()_+", "QDRWBJFUP:{}", "ASHTGYNEOI\"|", "ZXMCVKL<>?"], extra: [("`", "`", "~")])
    /// Tomisuke 配列(作者 とみすけ)．作者の JIS キーボードの配列図(https://tomisuke.com/tomisuke-keyboard-layout/)による．
    /// 「/」は「_」(ろ)のキーに置く．US 配列のキーボードには無いので，「`」のキーでも打てる
    static let tomisuke = LetterLayout(plain: ["@234567890]^", "1,.-;lrdyp[\\", "aoeiugntskf:", "xcvwqjhmbz"],
                                       shifted: ["`\"#$%&'()0}~", "!<>=+LRDYP{_", "AOEIUGNTSKF*", "XCVWQJHMBZ"], extra: [("_", "/", "?"), ("`", "/", "?")])
}

extension KeyboardLayout {
    /// OS が持たない配列の表．OS の配列に切り替えて打つ配列では nil
    public var letterLayout: LetterLayout? {
        switch self {
        case .system, .abc, .us, .dvorak, .dvorakQwertyCommand, .colemak: nil
        case .onishi: .onishi
        case .colemakDH: .colemakDH
        case .workman: .workman
        case .tomisuke: .tomisuke
        }
    }
}
