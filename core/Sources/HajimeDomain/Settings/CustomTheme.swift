import Foundation

/// 利用者が色や形を決めて保存したテーマ．元にしたテーマ(base)の描き方(角丸か立体の枠か)を使い，色と書体と形を上書きする
public struct CustomTheme: Sendable, Equatable, Hashable, Codable {
    /// 枝の線の形
    public enum BranchStyle: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
        case curved
        case straight
    }

    public var id: String
    public var name: String
    public var base: ThemePreference
    public var surface: HexColor
    public var text: HexColor
    /// 候補の横に添える説明(絵文字の名前)の文字
    public var textDetail: HexColor
    /// 番号・案内・位置などの文字
    public var textMuted: HexColor
    public var selection: HexColor
    public var selectionText: HexColor
    public var correction: HexColor
    public var line: HexColor
    /// 候補の書体の名前(PostScript 名)．nil なら元のテーマの書体
    public var fontName: String?
    /// 角の丸さ(pt)．0 で四角
    public var cornerRadius: Double
    public var branchStyle: BranchStyle

    /// textDetail を省くと，補助の文字から決める(defaultTextDetail)
    public init(id: String, name: String, base: ThemePreference, surface: HexColor, text: HexColor, textDetail: HexColor? = nil, textMuted: HexColor, selection: HexColor,
                selectionText: HexColor, correction: HexColor, line: HexColor, fontName: String? = nil,
                cornerRadius: Double = DefaultSettings.customThemeCornerRadius, branchStyle: BranchStyle = .curved) {
        self.id = id
        self.name = name
        self.base = base
        self.surface = surface
        self.text = text
        self.textDetail = textDetail ?? Self.defaultTextDetail(text: text, textMuted: textMuted, surface: surface)
        self.textMuted = textMuted
        self.selection = selection
        self.selectionText = selectionText
        self.correction = correction
        self.line = line
        self.fontName = fontName
        self.cornerRadius = cornerRadius
        self.branchStyle = branchStyle
    }

    /// 名前が空でなく長すぎず，角の丸さが範囲の中か．読み込んだテーマはこれを満たすものだけを使う
    public var isValid: Bool {
        !id.isEmpty && id.count <= DefaultSettings.maximumThemeIdentifierLength && !name.isEmpty && name.count <= DefaultSettings.maximumThemeNameLength
            && DefaultSettings.customThemeCornerRadiusRange.contains(cornerRadius)
            && (fontName.map { !$0.isEmpty && $0.count <= DefaultSettings.maximumThemeFontNameLength } ?? true)
    }

    /// 説明の文字の色を決めていないテーマ(この色が無いバージョンで作ったもの)の説明の文字．補助の文字と同じ色にする．
    /// 補助の文字が文字と同じ色なら，説明が候補と見分けられるよう，背景に近づけて薄くする．
    /// 候補ウィンドウ(Rust の candidate-ui の theme::default_text_detail)と同じ決め方
    public static func defaultTextDetail(text: HexColor, textMuted: HexColor, surface: HexColor) -> HexColor {
        textMuted == text ? text.faded(toward: surface, opacity: DefaultSettings.detailTextOpacity) : textMuted
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, base, surface, text, textDetail, textMuted, selection, selectionText, correction, line, fontName, cornerRadius, branchStyle
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            base: try container.decode(ThemePreference.self, forKey: .base),
            surface: try container.decode(HexColor.self, forKey: .surface),
            text: try container.decode(HexColor.self, forKey: .text),
            textDetail: try container.decodeIfPresent(HexColor.self, forKey: .textDetail),
            textMuted: try container.decode(HexColor.self, forKey: .textMuted),
            selection: try container.decode(HexColor.self, forKey: .selection),
            selectionText: try container.decode(HexColor.self, forKey: .selectionText),
            correction: try container.decode(HexColor.self, forKey: .correction),
            line: try container.decode(HexColor.self, forKey: .line),
            fontName: try container.decodeIfPresent(String.self, forKey: .fontName),
            cornerRadius: try container.decode(Double.self, forKey: .cornerRadius),
            branchStyle: try container.decode(BranchStyle.self, forKey: .branchStyle)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(base, forKey: .base)
        try container.encode(surface, forKey: .surface)
        try container.encode(text, forKey: .text)
        // 既定のままなら書かない．前のバージョンの端末と同期していても，色を変えるまではテーマの中身が変わらず，互いに書き直し続けない
        if textDetail != Self.defaultTextDetail(text: text, textMuted: textMuted, surface: surface) {
            try container.encode(textDetail, forKey: .textDetail)
        }
        try container.encode(textMuted, forKey: .textMuted)
        try container.encode(selection, forKey: .selection)
        try container.encode(selectionText, forKey: .selectionText)
        try container.encode(correction, forKey: .correction)
        try container.encode(line, forKey: .line)
        try container.encodeIfPresent(fontName, forKey: .fontName)
        try container.encode(cornerRadius, forKey: .cornerRadius)
        try container.encode(branchStyle, forKey: .branchStyle)
    }
}

/// 「#RRGGBB」の形の色
public struct HexColor: Sendable, Equatable, Hashable, Codable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init?(_ text: String) {
        let digits = text.hasPrefix("#") ? text.dropFirst() : Substring(text)
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: UInt8(value >> 16 & 0xFF), green: UInt8(value >> 8 & 0xFF), blue: UInt8(value & 0xFF))
    }

    /// 0〜1 の sRGB の成分(色を選ぶ部品が返す色)から作る．範囲の外の成分(拡張 sRGB の色)は 0 か 1 に寄せる
    public init(srgbRed red: Double, green: Double, blue: Double) {
        func channel(_ value: Double) -> UInt8 {
            UInt8((min(max(value.isNaN ? 0 : value, 0), 1) * 255).rounded())
        }
        self.init(red: channel(red), green: channel(green), blue: channel(blue))
    }

    public var hex: String {
        let digits = "0123456789ABCDEF".map { $0 }
        return "#" + [red, green, blue].map { "\(digits[Int($0 >> 4)])\(digits[Int($0 & 0x0F)])" }.joined()
    }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let color = HexColor(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "色は #RRGGBB の形"))
        }
        self = color
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }
}

extension HexColor {
    /// WCAG 2.2 の相対輝度(tools/tokens/check_contrast.py と同じ式)
    public var relativeLuminance: Double {
        func linear(_ channel: UInt8) -> Double {
            let value = Double(channel) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2.2 のコントラスト比(1〜21)
    public func contrastRatio(with other: HexColor) -> Double {
        let (lighter, darker) = (max(relativeLuminance, other.relativeLuminance), min(relativeLuminance, other.relativeLuminance))
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// background に近づけて薄くした色．opacity の濃さから始め，minimum のコントラスト比に届くまで 1% ずつ濃くする．
    /// もとの色が届かなければもとの色．候補ウィンドウ(Rust の candidate-ui の Color::faded_toward)と同じ計算
    public func faded(toward background: HexColor, opacity: Double, minimum: Double = DefaultSettings.minimumTextContrast) -> HexColor {
        for percent in Int((opacity * 100).rounded())..<100 {
            func channel(_ own: UInt8, _ under: UInt8) -> UInt8 {
                UInt8((Int(own) * percent + Int(under) * (100 - percent) + 50) / 100)
            }
            let color = HexColor(red: channel(red, background.red), green: channel(green, background.green), blue: channel(blue, background.blue))
            if color.contrastRatio(with: background) >= minimum { return color }
        }
        return self
    }
}

extension CustomTheme {
    /// 文字と背景のコントラストを確かめる組み合わせ．基準は design/tokens/tokens.json の既成のテーマと同じ
    public enum ContrastPair: Sendable, Equatable, CaseIterable {
        /// 文字と背景
        case text
        /// 説明の文字と背景
        case textDetail
        /// 補助の文字と背景
        case textMuted
        /// 選択中の文字と選択の色
        case selectionText
        /// 修正の印と背景
        case correction

        /// 求めるコントラスト比．文字は 4.5，印(下線)は 3
        public var minimum: Double {
            self == .correction ? DefaultSettings.minimumMarkContrast : DefaultSettings.minimumTextContrast
        }
    }

    public func contrastRatio(of pair: ContrastPair) -> Double {
        switch pair {
        case .text: text.contrastRatio(with: surface)
        case .textDetail: textDetail.contrastRatio(with: surface)
        case .textMuted: textMuted.contrastRatio(with: surface)
        case .selectionText: selectionText.contrastRatio(with: selection)
        case .correction: correction.contrastRatio(with: surface)
        }
    }

    /// 基準に届かず読みにくい組み合わせ
    public var lowContrastPairs: [ContrastPair] {
        ContrastPair.allCases.filter { contrastRatio(of: $0) < $0.minimum }
    }
}
