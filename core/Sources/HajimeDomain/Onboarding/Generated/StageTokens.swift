// このファイルは tools/tokens/generate_swift.py が design/tokens/tokens.json から作る．手で編集しない．

/// 初期設定の舞台の色(design/tokens/tokens.json の onboarding-sky)
public enum StageTokens {
    public static let backdrop = StageColor(0x06071A)
    public static let paper = StageColor(0xFEFDFA)
    public static let white = StageColor(0xFFFDF9)
    public static let ink = StageColor(0x17151F)
    public static let quietInk = StageColor(0x6A6558)
    public static let rule = StageColor(0xE8E3DA)
    public static let caret = StageColor(0xFFDBD6)
    public static let chip = StageColor(0x5C5770)
    public static let notice = StageColor(0xBF2433)
    public static let ribbon = StageColor(0xF4F1FF)
    public static let ribbonBack = StageColor(0xFF9C93)
    public static let ribbonCaret = StageColor(0xFF7F87)
    public static let key = StageColor(0x808096)
    public static let backdropOpacity = 0.62
    static let themes: [StagePalette] = [
        [StageColor(0x2B1FC4), StageColor(0x7A63FF), StageColor(0xFF6B7E), StageColor(0xFFC7A0)],
        [StageColor(0x1E33D6), StageColor(0x5F86FF), StageColor(0xA6D0FF), StageColor(0xF0DBFF)],
        [StageColor(0x141A4A), StageColor(0x3E49B0), StageColor(0x98A2FF), StageColor(0xFF9E85)],
        [StageColor(0x5B6B86), StageColor(0x93A3B8), StageColor(0xCDD3DB), StageColor(0xF2E6D8)],
        [StageColor(0x2A0A5E), StageColor(0x7A2A9E), StageColor(0xFF3F9B), StageColor(0xFFC766)],
        [StageColor(0xA8323C), StageColor(0xE8705A), StageColor(0xF6B07C), StageColor(0xFCE6BC)],
        [StageColor(0x45109A), StageColor(0xC527B0), StageColor(0xFF5A9D), StageColor(0x74E8EE)],
        [StageColor(0x0A5A45), StageColor(0x2FA06C), StageColor(0xA9DD86), StageColor(0xF8EA94)],
        [StageColor(0x2F5880), StageColor(0x78A9C8), StageColor(0xCFE0E0), StageColor(0xFAD5B8)],
        [StageColor(0x101014), StageColor(0x4A4A55), StageColor(0x00A5B8), StageColor(0xFFE600)],
    ]
    static let chapters: [StagePalette] = [
        [StageColor(0x0F2F9E), StageColor(0x2F7BFF), StageColor(0x6FD0F5), StageColor(0xD9F4E6)],
        [StageColor(0x4A1D9E), StageColor(0x9A5BEE), StageColor(0xF58BC2), StageColor(0xFFDDB8)],
        [StageColor(0x06505A), StageColor(0x159C94), StageColor(0x8FDDB0), StageColor(0xF6EFAE)],
        [StageColor(0xB2331B), StageColor(0xF2753A), StageColor(0xFFB55E), StageColor(0xFFE7B0)],
        [StageColor(0x7E1140), StageColor(0xE0426A), StageColor(0xFF9486), StageColor(0xFFDDB4)],
        [StageColor(0x0C1B4D), StageColor(0x2C4FA8), StageColor(0x7C9BE8), StageColor(0xF2C7D8)],
        [StageColor(0x0C5136), StageColor(0x3C9A5E), StageColor(0xB3DB82), StageColor(0xFAEFA6)],
        [StageColor(0x2A2393), StageColor(0x6A6BF0), StageColor(0xB9A6FF), StageColor(0xFFD2CC)],
        [StageColor(0x82205E), StageColor(0xE2568F), StageColor(0xFFA17E), StageColor(0xFFE3A6)],
        [StageColor(0x14324F), StageColor(0x3B78A2), StageColor(0x9FCFD2), StageColor(0xF7E0BE)],
    ]
    static let rain: StagePalette = [StageColor(0x173A9E), StageColor(0x4A7FE0), StageColor(0x8FB9EC), StageColor(0xC9DDF2)]
    static let sun: StagePalette = [StageColor(0xE8472B), StageColor(0xFF8A3A), StageColor(0xFFBE55), StageColor(0xFFE9AE)]
    static let night: StagePalette = [StageColor(0x080C38), StageColor(0x242A85), StageColor(0x5B4FC0), StageColor(0xB7A2F0)]
    static let still: StagePalette = [StageColor(0x3C3C49), StageColor(0x63636F), StageColor(0x8B8B97), StageColor(0xB4B4BE)]
}
