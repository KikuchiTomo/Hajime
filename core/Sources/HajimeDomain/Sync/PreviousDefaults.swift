/// 既定を変えた項目の，前の既定の値を書き足す(SettingsSchema のバージョン 23 → 24)．
/// 保存するときは全部の項目を書くが，項目を足す前に保存したきりのファイルには無い項目がある．何もしないと，読むときに今の既定になって，
/// 前から使っている人の動きが変わる．それを避けるため，無い項目には，そのファイルを読んでいた版の既定を書く
///
/// 既定を変えるときは，形式のバージョンを上げ，前の既定をここと同じ形で書き足す
enum PreviousDefaults {
    /// バージョン 23 の既定のうち，バージョン 24 で変えたもの
    static let version23: [String: JSONValue] = [
        "convertingArrowStyle": .string(ConvertingArrowStyle.automatic.rawValue),
        "remembersRejectedCorrections": .bool(false),
        "handwriting": .bool(false),
        "recordsUsage": .bool(true),
        "showsModeIndicator": .bool(true),
    ]

    static func upgrade(_ object: inout [String: JSONValue]) {
        object.merge(version23) { saved, _ in saved }
    }
}
